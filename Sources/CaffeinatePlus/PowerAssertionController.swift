import Foundation
import IOKit.pwr_mgt

/// Manages IOKit power assertions in-process and exposes their state to the UI.
///
/// Assertions are owned by this process, so the OS releases them automatically
/// if the app exits or crashes — no orphaned helper process can keep the Mac awake.
@MainActor
final class PowerAssertionController: ObservableObject {
    /// True while at least one assertion is held.
    @Published private(set) var isActive = false
    /// The most recent settings used to create the assertions.
    @Published private(set) var lastSettings: CaffeinateSettings?
    /// A user-facing error string from the last start attempt.
    @Published var lastError: String?

    /// Notifies AppKit when state changes so the menu can refresh.
    var onStateChange: (() -> Void)?

    private var assertionIDs: [IOPMAssertionID] = []
    private var durationTimer: DispatchSourceTimer?
    private var pidExitSource: DispatchSourceProcess?

    private static let assertionNamePrefix = "Caffeinate+"

    /// Creates power assertions matching the provided settings.
    func start(with settings: CaffeinateSettings) {
        stop()
        lastError = nil

        guard settings.hasAnyFlag else {
            lastError = "Select at least one assertion flag."
            notifyStateChange()
            return
        }

        if settings.waitPid > 0 {
            let pid = pid_t(settings.waitPid)
            guard kill(pid, 0) == 0 || errno == EPERM else {
                lastError = "No process with PID \(settings.waitPid)."
                notifyStateChange()
                return
            }
        }

        var failures: [String] = []
        for (assertionType, label) in Self.assertionTypes(for: settings) {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                assertionType as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "\(Self.assertionNamePrefix): \(label)" as CFString,
                &id
            )
            if result == kIOReturnSuccess {
                assertionIDs.append(id)
            } else {
                failures.append(label)
            }
        }

        if settings.userActivity {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionDeclareUserActivity(
                "\(Self.assertionNamePrefix): user activity" as CFString,
                kIOPMUserActiveLocal,
                &id
            )
            // Declared activity is a momentary pulse; the returned assertion
            // times out on its own, so it is not tracked for release.
            if result != kIOReturnSuccess {
                failures.append("User")
            }
        }

        guard !assertionIDs.isEmpty || (settings.userActivity && failures.isEmpty) else {
            lastError = "Failed to create assertions: \(failures.joined(separator: ", "))"
            notifyStateChange()
            return
        }

        if !failures.isEmpty {
            lastError = "Some assertions failed: \(failures.joined(separator: ", "))"
        }

        if settings.durationMinutes > 0 {
            scheduleDurationStop(minutes: settings.durationMinutes)
        }

        if settings.waitPid > 0 {
            watchPidExit(pid_t(settings.waitPid))
        }

        isActive = true
        lastSettings = settings
        notifyStateChange()
    }

    /// Releases all held assertions and cancels timers/watchers.
    func stop() {
        for id in assertionIDs {
            IOPMAssertionRelease(id)
        }
        assertionIDs.removeAll()

        durationTimer?.cancel()
        durationTimer = nil
        pidExitSource?.cancel()
        pidExitSource = nil

        isActive = false
        notifyStateChange()
    }

    /// Maps enabled settings to IOKit assertion types with display labels.
    /// Internal for unit testing.
    static func assertionTypes(for settings: CaffeinateSettings) -> [(String, String)] {
        var types: [(String, String)] = []
        if settings.preventDisplaySleep {
            types.append((kIOPMAssertionTypePreventUserIdleDisplaySleep as String, "Display"))
        }
        if settings.preventIdleSleep {
            types.append((kIOPMAssertionTypePreventUserIdleSystemSleep as String, "Idle"))
        }
        if settings.preventDiskSleep {
            // The PreventDiskIdle constant is a C macro not imported into Swift.
            types.append(("PreventDiskIdle", "Disk"))
        }
        if settings.preventSystemSleep {
            types.append((kIOPMAssertionTypePreventSystemSleep as String, "System"))
        }
        return types
    }

    /// Stops the assertions after the configured duration elapses.
    private func scheduleDurationStop(minutes: Int) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(minutes * 60))
        timer.setEventHandler { [weak self] in
            self?.stop()
        }
        timer.resume()
        durationTimer = timer
    }

    /// Stops the assertions when the watched process exits.
    private func watchPidExit(_ pid: pid_t) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            self?.stop()
        }
        source.resume()
        pidExitSource = source
    }

    /// Centralizes state change notifications.
    private func notifyStateChange() {
        onStateChange?()
    }
}

/// The controller is confined to the main actor but must be captured by a @Sendable closure.
extension PowerAssertionController: @unchecked Sendable {}
