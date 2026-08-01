import AppKit
import SwiftUI

/// App delegate that owns the status item, menu, and settings window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Owns the IOKit power assertions.
    private let controller = PowerAssertionController()
    private let watchdogController = WatchdogController()
    private var statusItem: NSStatusItem?
    private var statusTextItem: NSMenuItem?
    private var summaryItems: [NSMenuItem] = []
    private var errorItem: NSMenuItem?
    private var toggleButton: NSButton?
    private var toggleView: NSView?
    private var watchdogStatusItem: NSMenuItem?
    private var watchdogSummaryItems: [NSMenuItem] = []
    private var watchdogStatsItem: NSMenuItem?
    private var watchdogNoteItem: NSMenuItem?
    private var watchdogErrorItem: NSMenuItem?
    private var watchdogToggleButton: NSButton?
    private var watchdogToggleView: NSView?
    private var settingsWindow: NSWindow?
    private var sigtermSource: DispatchSourceSignal?

    /// Configures defaults and builds the menu bar UI.
    func applicationDidFinishLaunching(_ notification: Notification) {
        SettingsDefaults.register()
        WatchdogDefaults.register()
        setupStatusItem()
        controller.onStateChange = { [weak self] in
            self?.refreshMenu()
        }
        watchdogController.onStateChange = { [weak self] in
            self?.refreshMenu()
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDefaultsChanged),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
        refreshMenu()

        // Route SIGTERM (launchctl bootout, logout, plain `kill`) through the
        // normal quit path so throttled processes and Spotlight are restored.
        signal(SIGTERM, SIG_IGN)
        let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm.setEventHandler {
            Task { @MainActor in
                NSApplication.shared.terminate(nil)
            }
        }
        sigterm.resume()
        sigtermSource = sigterm

        let watchdogEnabled = UserDefaults.standard.bool(forKey: WatchdogKeys.enabled)
        let settings = currentWatchdogSettings()
        watchdogController.reconcileSpotlightAtLaunch(
            watchdogStartsNow: watchdogEnabled,
            managingEnabled: settings.manageSpotlightIndexing
        )
        if watchdogEnabled {
            watchdogController.start(with: settings)
        }
    }

    /// Restores app-owned system state (Spotlight indexing, throttled
    /// processes) before the app terminates.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard watchdogController.needsSpotlightRestoreOnQuit else {
            watchdogController.prepareForTermination {}
            return .terminateNow
        }
        watchdogController.prepareForTermination {
            Task { @MainActor in
                NSApplication.shared.reply(toApplicationShouldTerminate: true)
            }
        }
        // Failsafe: never hang the quit on a stuck admin prompt.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            NSApplication.shared.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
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

        // --- Watchdog section ---
        let watchdogStatusItem = NSMenuItem(title: "Host Watchdog is inactive", action: nil, keyEquivalent: "")
        watchdogStatusItem.isEnabled = false
        menu.addItem(watchdogStatusItem)

        let watchdogSummaryItems = (0..<4).map { _ in
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.isHidden = true
            menu.addItem(item)
            return item
        }

        let watchdogStatsItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        watchdogStatsItem.isEnabled = false
        watchdogStatsItem.isHidden = true
        menu.addItem(watchdogStatsItem)

        let watchdogNoteItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        watchdogNoteItem.isEnabled = false
        watchdogNoteItem.isHidden = true
        menu.addItem(watchdogNoteItem)

        let watchdogErrorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        watchdogErrorItem.isEnabled = false
        watchdogErrorItem.isHidden = true
        menu.addItem(watchdogErrorItem)

        menu.addItem(.separator())

        let watchdogToggleItem = NSMenuItem()
        let watchdogToggleView = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 30))
        let watchdogToggleButton = NSButton(title: "Off", target: self, action: #selector(toggleWatchdog))
        watchdogToggleButton.setButtonType(.momentaryPushIn)
        watchdogToggleButton.isBordered = false
        watchdogToggleButton.wantsLayer = true
        watchdogToggleButton.layer?.cornerRadius = 6
        watchdogToggleButton.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        watchdogToggleButton.frame = watchdogToggleView.bounds.insetBy(dx: 8, dy: 4)
        watchdogToggleButton.autoresizingMask = [.width, .height]
        watchdogToggleView.addSubview(watchdogToggleButton)
        watchdogToggleItem.view = watchdogToggleView
        menu.addItem(watchdogToggleItem)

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
        self.watchdogStatusItem = watchdogStatusItem
        self.watchdogSummaryItems = watchdogSummaryItems
        self.watchdogStatsItem = watchdogStatsItem
        self.watchdogNoteItem = watchdogNoteItem
        self.watchdogErrorItem = watchdogErrorItem
        self.watchdogToggleButton = watchdogToggleButton
        self.watchdogToggleView = watchdogToggleView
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

    /// Starts or stops the host watchdog.
    @objc private func toggleWatchdog() {
        if watchdogController.isActive {
            watchdogController.stop()
            UserDefaults.standard.set(false, forKey: WatchdogKeys.enabled)
        } else {
            UserDefaults.standard.set(true, forKey: WatchdogKeys.enabled)
            watchdogController.start(with: currentWatchdogSettings())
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
            .environmentObject(controller)
            .environmentObject(watchdogController))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 750),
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

    /// Terminates the app from the menu item. Cleanup (un-throttle, Spotlight
    /// restore) happens in applicationShouldTerminate.
    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    /// Responds to UserDefaults changes to keep the menu up to date.
    @objc private func userDefaultsChanged() {
        refreshMenu()
        syncWatchdogState()
    }

    /// Starts or stops the watchdog based on the current UserDefaults value.
    private func syncWatchdogState() {
        let enabled = UserDefaults.standard.bool(forKey: WatchdogKeys.enabled)
        let settings = currentWatchdogSettings()
        if enabled && !watchdogController.isActive {
            watchdogController.start(with: settings)
        } else if !enabled && watchdogController.isActive {
            watchdogController.stop()
        } else if enabled && watchdogController.isActive && settings != watchdogController.lastSettings {
            watchdogController.updateSettingsIfNeeded(settings)
        }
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

        // --- Watchdog UI refresh ---
        let wdActive = watchdogController.isActive
        let wdSettings = wdActive ? (watchdogController.lastSettings ?? currentWatchdogSettings()) : currentWatchdogSettings()

        watchdogStatusItem?.title = wdActive ? "Host Watchdog is active" : "Host Watchdog is inactive"

        let wdLines = wdSettings.summaryLines()
        for (index, item) in watchdogSummaryItems.enumerated() {
            if index < wdLines.count {
                item.title = wdLines[index]
                item.isHidden = false
            } else {
                item.title = ""
                item.isHidden = true
            }
        }

        if wdActive && watchdogController.totalActionCount > 0 {
            var statsTitle = "Actions: \(watchdogController.totalActionCount)"
            if let action = watchdogController.lastAction {
                statsTitle += " — last: \(action)"
            }
            if !watchdogController.backoffNames.isEmpty {
                statsTitle += " (backing off: \(watchdogController.backoffNames.joined(separator: ", ")))"
            }
            watchdogStatsItem?.title = statsTitle
            watchdogStatsItem?.isHidden = false
        } else {
            watchdogStatsItem?.title = ""
            watchdogStatsItem?.isHidden = true
        }

        if let note = watchdogController.spotlightNote, !note.isEmpty {
            watchdogNoteItem?.title = note
            watchdogNoteItem?.isHidden = false
        } else {
            watchdogNoteItem?.title = ""
            watchdogNoteItem?.isHidden = true
        }

        if let error = watchdogController.lastError, !error.isEmpty {
            watchdogErrorItem?.title = error
            watchdogErrorItem?.isHidden = false
        } else {
            watchdogErrorItem?.title = ""
            watchdogErrorItem?.isHidden = true
        }

        let wdToggleTitle = wdActive ? "On" : "Off"
        let wdToggleColor = wdActive ? NSColor.systemGreen : NSColor.systemGray
        watchdogToggleButton?.title = wdToggleTitle
        watchdogToggleButton?.contentTintColor = .white
        watchdogToggleButton?.layer?.backgroundColor = wdToggleColor.withAlphaComponent(0.9).cgColor
    }

    /// Keeps the toggle button width aligned with the menu width.
    func menuWillOpen(_ menu: NSMenu) {
        resizeToggleViews(for: menu)
    }

    /// Resizes the custom toggle views to match the menu's computed width.
    private func resizeToggleViews(for menu: NSMenu) {
        let menuWidth = menu.size.width
        guard menuWidth > 0 else { return }

        if let toggleView, let toggleButton {
            toggleView.frame.size.width = menuWidth
            toggleButton.frame = toggleView.bounds.insetBy(dx: 8, dy: 4)
        }
        if let watchdogToggleView, let watchdogToggleButton {
            watchdogToggleView.frame.size.width = menuWidth
            watchdogToggleButton.frame = watchdogToggleView.bounds.insetBy(dx: 8, dy: 4)
        }
    }

    /// Reads the current caffeinate settings from UserDefaults.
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

    /// Reads the current watchdog settings from UserDefaults.
    private func currentWatchdogSettings() -> WatchdogSettings {
        let defaults = UserDefaults.standard
        return WatchdogSettings(
            pollInterval: max(10, defaults.integer(forKey: WatchdogKeys.pollInterval)),
            cpuThreshold: max(1, min(100, defaults.integer(forKey: WatchdogKeys.cpuThreshold))),
            watchSpotlight: defaults.bool(forKey: WatchdogKeys.watchSpotlight),
            watchMedia: defaults.bool(forKey: WatchdogKeys.watchMedia),
            manageSpotlightIndexing: defaults.bool(forKey: WatchdogKeys.manageSpotlightIndexing),
            action: WatchdogAction(rawValue: defaults.string(forKey: WatchdogKeys.action) ?? "") ?? .kill,
            logRetentionDays: max(1, min(30, defaults.integer(forKey: WatchdogKeys.logRetentionDays))),
            extraTargets: WatchdogSettings.parseExtraTargets(defaults.string(forKey: WatchdogKeys.extraTargets) ?? "")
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
