import AppKit
import SwiftUI

/// App delegate that owns the status item, menu, and settings window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Controls the underlying `caffeinate` process.
    private let controller = CaffeinateController()
    private var statusItem: NSStatusItem?
    private var statusTextItem: NSMenuItem?
    private var summaryItems: [NSMenuItem] = []
    private var errorItem: NSMenuItem?
    private var toggleButton: NSButton?
    private var toggleView: NSView?
    private var settingsWindow: NSWindow?

    /// Configures defaults and builds the menu bar UI.
    func applicationDidFinishLaunching(_ notification: Notification) {
        SettingsDefaults.register()
        setupStatusItem()
        controller.onStateChange = { [weak self] in
            self?.refreshMenu()
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDefaultsChanged),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
        refreshMenu()
    }

    /// Creates the status item and its menu entries.
    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "cup.and.saucer", accessibilityDescription: "Caffeinate+")

        let menu = NSMenu()
        let statusItem = NSMenuItem(title: "Caffeinate is inactive", action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)

        let summaryItems = (0..<4).map { _ in
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.isHidden = true
            menu.addItem(item)
            return item
        }

        let errorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        errorItem.isEnabled = false
        errorItem.isHidden = true
        menu.addItem(errorItem)

        menu.addItem(.separator())

        let toggleItem = NSMenuItem()
        let toggleView = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 30))
        let toggleButton = NSButton(title: "Off", target: self, action: #selector(toggleCaffeinate))
        toggleButton.setButtonType(.momentaryPushIn)
        toggleButton.isBordered = false
        toggleButton.wantsLayer = true
        toggleButton.layer?.cornerRadius = 6
        toggleButton.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        toggleButton.frame = toggleView.bounds.insetBy(dx: 8, dy: 4)
        toggleButton.autoresizingMask = [.width, .height]
        toggleView.addSubview(toggleButton)
        toggleItem.view = toggleView
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Quit Caffeinate+", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        menu.delegate = self

        self.statusItem = item
        self.statusTextItem = statusItem
        self.summaryItems = summaryItems
        self.errorItem = errorItem
        self.toggleButton = toggleButton
        self.toggleView = toggleView
    }

    /// Starts or stops caffeinate depending on the current state.
    @objc private func toggleCaffeinate() {
        if controller.isActive {
            controller.stop()
        } else {
            controller.start(with: currentSettings())
        }
        refreshMenu()
    }

    /// Shows the settings window, creating it if needed.
    @objc private func openSettings() {
        if settingsWindow == nil {
            let hostingController = NSHostingController(rootView: SettingsView { [weak self] settings in
                self?.controller.start(with: settings)
                self?.refreshMenu()
            }
            .environmentObject(controller))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Caffeinate+ Settings"
            window.contentViewController = hostingController
            window.center()
            window.isReleasedWhenClosed = false
            settingsWindow = window
        }

        settingsWindow?.center()
        NSApplication.shared.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
    }

    /// Terminates the app from the menu item.
    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    /// Responds to UserDefaults changes to keep the menu up to date.
    @objc private func userDefaultsChanged() {
        refreshMenu()
    }

    /// Updates menu titles, enabled states, and the status icon.
    private func refreshMenu() {
        let settings = currentSettings()
        let summarySettings = controller.isActive ? (controller.lastSettings ?? settings) : settings
        let statusTitle = controller.isActive ? "Caffeinate is active" : "Caffeinate is inactive"

        statusTextItem?.title = statusTitle
        let summaryLines = summarySettings.summaryLines()
        for (index, item) in summaryItems.enumerated() {
            if index < summaryLines.count {
                item.title = summaryLines[index]
                item.isHidden = false
            } else {
                item.title = ""
                item.isHidden = true
            }
        }

        if let error = controller.lastError, !error.isEmpty {
            errorItem?.title = error
            errorItem?.isHidden = false
        } else {
            errorItem?.title = ""
            errorItem?.isHidden = true
        }

        let isActive = controller.isActive
        let canStart = settings.hasAnyFlag
        let toggleTitle = isActive ? "On" : "Off"
        let toggleColor = isActive ? NSColor.systemGreen : NSColor.systemGray

        toggleButton?.title = toggleTitle
        toggleButton?.contentTintColor = .white
        toggleButton?.layer?.backgroundColor = toggleColor.withAlphaComponent(0.9).cgColor
        toggleButton?.isEnabled = isActive || canStart

        let symbolName = isActive ? "cup.and.saucer.fill" : "cup.and.saucer"
        statusItem?.button?.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Caffeinate+")
    }

    /// Keeps the toggle button width aligned with the menu width.
    func menuWillOpen(_ menu: NSMenu) {
        resizeToggleView(for: menu)
    }

    /// Resizes the custom toggle view to match the menu's computed width.
    private func resizeToggleView(for menu: NSMenu) {
        guard let toggleView, let toggleButton else { return }
        let menuWidth = menu.size.width
        guard menuWidth > 0 else { return }
        toggleView.frame.size.width = menuWidth
        toggleButton.frame = toggleView.bounds.insetBy(dx: 8, dy: 4)
    }

    /// Reads the current settings from UserDefaults.
    private func currentSettings() -> CaffeinateSettings {
        let defaults = UserDefaults.standard
        return CaffeinateSettings(
            preventDisplaySleep: defaults.bool(forKey: SettingsKeys.preventDisplaySleep),
            preventIdleSleep: defaults.bool(forKey: SettingsKeys.preventIdleSleep),
            preventDiskSleep: defaults.bool(forKey: SettingsKeys.preventDiskSleep),
            preventSystemSleep: defaults.bool(forKey: SettingsKeys.preventSystemSleep),
            userActivity: defaults.bool(forKey: SettingsKeys.userActivity),
            durationMinutes: max(0, defaults.integer(forKey: SettingsKeys.durationMinutes)),
            waitPid: max(0, defaults.integer(forKey: SettingsKeys.waitPid))
        )
    }
}

@main
enum CaffeinatePlusMain {
    /// Starts the AppKit run loop for the menu bar app.
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
