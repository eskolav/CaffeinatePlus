import AppKit
import SwiftUI

/// Settings window content for Caffeinate+.
struct SettingsView: View {
    @EnvironmentObject private var controller: PowerAssertionController
    @EnvironmentObject private var watchdogController: WatchdogController

    @AppStorage(SettingsKeys.preventDisplaySleep) private var preventDisplaySleep = false
    @AppStorage(SettingsKeys.preventIdleSleep) private var preventIdleSleep = true
    @AppStorage(SettingsKeys.preventDiskSleep) private var preventDiskSleep = false
    @AppStorage(SettingsKeys.preventSystemSleep) private var preventSystemSleep = false
    @AppStorage(SettingsKeys.userActivity) private var userActivity = false
    @AppStorage(SettingsKeys.durationMinutes) private var durationMinutes = 0
    @AppStorage(SettingsKeys.waitPid) private var waitPid = 0

    @AppStorage(WatchdogKeys.enabled) private var watchdogEnabled = false
    @AppStorage(WatchdogKeys.pollInterval) private var watchdogPollInterval = 30
    @AppStorage(WatchdogKeys.cpuThreshold) private var watchdogCPUThreshold = 50
    @AppStorage(WatchdogKeys.watchSpotlight) private var watchSpotlight = true
    @AppStorage(WatchdogKeys.watchMedia) private var watchMedia = true
    @AppStorage(WatchdogKeys.manageSpotlightIndexing) private var manageSpotlightIndexing = false
    @AppStorage(WatchdogKeys.action) private var watchdogAction = WatchdogAction.kill.rawValue
    @AppStorage(WatchdogKeys.logRetentionDays) private var watchdogLogRetentionDays = 7

    @State private var baselineSettings: CaffeinateSettings?
    @State private var recentEvents: [WatchdogEvent] = []

    private let onApply: (CaffeinateSettings) -> Void

    init(onApply: @escaping (CaffeinateSettings) -> Void) {
        self.onApply = onApply
    }

    /// Main settings layout with grouped sections.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Sleep Assertions") {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingToggleRow(
                            title: "Prevent display sleep (-d)",
                            description: "Keeps the screen awake; useful for presentations or watching video.",
                            isOn: $preventDisplaySleep
                        )

                        SettingToggleRow(
                            title: "Prevent idle sleep (-i)",
                            description: "Prevents idle sleep while active. Matches caffeinate's default behavior.",
                            isOn: $preventIdleSleep
                        )

                        SettingToggleRow(
                            title: "Prevent disk sleep (-m)",
                            description: "Keeps disks from sleeping; useful for long disk operations.",
                            isOn: $preventDiskSleep
                        )

                        SettingToggleRow(
                            title: "Prevent system sleep on AC power (-s)",
                            description: "Prevents system sleep when connected to power. No effect on battery.",
                            isOn: $preventSystemSleep
                        )

                        SettingToggleRow(
                            title: "Send user activity pulse (-u)",
                            description: "Declares user activity once; best used with other assertions or duration.",
                            isOn: $userActivity
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }

                GroupBox("Timing") {
                    VStack(alignment: .leading, spacing: 12) {
                        DurationRow(durationMinutes: $durationMinutes)
                        WaitPidRow(waitPid: $waitPid)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }

                VStack(alignment: .trailing, spacing: 6) {
                    if !currentSettings.hasAnyFlag {
                        Text("Select at least one assertion flag to enable Apply.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Button("Apply") {
                        let settings = currentSettings
                        onApply(settings)
                        baselineSettings = settings
                    }
                    .disabled(!canApply)
                    .keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)

                GroupBox("Host Watchdog") {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingToggleRow(
                            title: "Enable watchdog",
                            description: "Starts the Host Watchdog now and automatically on future launches.",
                            isOn: $watchdogEnabled
                        )

                        VStack(alignment: .leading, spacing: 6) {
                            Picker("Action", selection: $watchdogAction) {
                                Text("Kill (SIGTERM, then SIGKILL)").tag(WatchdogAction.kill.rawValue)
                                Text("Throttle (background priority)").tag(WatchdogAction.throttle.rawValue)
                            }
                            .pickerStyle(.radioGroup)
                            SettingHelpText(text: "Kill terminates the process gracefully and force-kills it after 5 seconds; repeated respawns trigger a 30-minute backoff. Throttle keeps the process running but moves it to the low-priority background band (like taskpolicy -b).")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 12) {
                                Stepper(value: $watchdogPollInterval, in: 10...300, step: 10) {
                                    Text("Poll interval (seconds)")
                                }
                                TextField("30", value: $watchdogPollInterval, format: .number)
                                    .frame(width: 60)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            SettingHelpText(text: "How often to check for high-CPU background processes. Minimum 10 seconds.")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 12) {
                                Stepper(value: $watchdogCPUThreshold, in: 10...100, step: 10) {
                                    Text("CPU threshold (%)")
                                }
                                TextField("50", value: $watchdogCPUThreshold, format: .number)
                                    .frame(width: 60)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            SettingHelpText(text: "Target processes using more CPU than this will be killed.")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Divider()

                        SettingToggleRow(
                            title: "Watch Spotlight processes",
                            description: "Monitors mdworker_shared and mdworker.",
                            isOn: $watchSpotlight
                        )

                        SettingToggleRow(
                            title: "Watch Photos & Media processes",
                            description: "Monitors photoanalysisd, mediaanalysisd, and mediaanalysisd-access.",
                            isOn: $watchMedia
                        )

                        SettingToggleRow(
                            title: "Manage Spotlight indexing (requires admin)",
                            description: "Disables system-wide Spotlight indexing via mdutil while the watchdog runs, and restores it on stop or quit. Shows a password prompt. If indexing was already disabled outside this app, it is left untouched.",
                            isOn: $manageSpotlightIndexing
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }

                GroupBox("Watchdog History") {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 12) {
                                Stepper(value: $watchdogLogRetentionDays, in: 1...30, step: 1) {
                                    Text("Keep log entries (days)")
                                }
                                TextField("7", value: $watchdogLogRetentionDays, format: .number)
                                    .frame(width: 60)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            SettingHelpText(text: "Watchdog actions are logged so you can review what was killed or throttled, and when. Older entries are pruned automatically.")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Divider()

                        if recentEvents.isEmpty {
                            Text("No watchdog actions recorded yet.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(recentEvents.enumerated()), id: \.offset) { _, event in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(event.date, format: .dateTime.day().month().hour().minute())
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(.secondary)
                                        Text(event.displayText)
                                            .font(.caption)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Button("Open Log File") {
                            NSWorkspace.shared.activateFileViewerSelecting([watchdogController.eventLog.logFileURL])
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 520, minHeight: 750)
        .onAppear {
            if baselineSettings == nil {
                baselineSettings = currentSettings
            }
            reloadEvents()
        }
        .onReceive(controller.$lastSettings) { newValue in
            if let newValue {
                baselineSettings = newValue
            }
        }
        .onReceive(watchdogController.$totalActionCount) { _ in
            reloadEvents()
        }
    }

    /// Refreshes the recent-events list from the persistent log.
    private func reloadEvents() {
        recentEvents = watchdogController.eventLog.recentEvents(limit: 20)
    }

    /// Builds the settings snapshot from the current AppStorage values.
    private var currentSettings: CaffeinateSettings {
        CaffeinateSettings(
            preventDisplaySleep: preventDisplaySleep,
            preventIdleSleep: preventIdleSleep,
            preventDiskSleep: preventDiskSleep,
            preventSystemSleep: preventSystemSleep,
            userActivity: userActivity,
            durationMinutes: max(0, durationMinutes),
            waitPid: max(0, waitPid)
        )
    }

    /// True when the user has changed settings from the last applied snapshot.
    private var isDirty: Bool {
        guard let baselineSettings else {
            return false
        }
        return currentSettings != baselineSettings
    }

    /// Apply is enabled only when settings changed and are valid.
    private var canApply: Bool {
        isDirty && currentSettings.hasAnyFlag
    }
}

/// Toggle row with a descriptive caption beneath it.
private struct SettingToggleRow: View {
    let title: String
    let description: String
    @Binding var isOn: Bool

    /// Builds the toggle and its helper text.
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: $isOn)
            SettingHelpText(text: description)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Stepper row for the duration option.
private struct DurationRow: View {
    @Binding var durationMinutes: Int

    /// Builds the duration control and its helper text.
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Stepper(value: $durationMinutes, in: 0...1440, step: 5) {
                    Text("Duration (minutes) (-t)")
                }
                TextField("0", value: $durationMinutes, format: .number)
                    .frame(width: 60)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            SettingHelpText(text: "Set to 0 for unlimited. Assertions are released after the duration elapses.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Text field row for the wait PID option.
private struct WaitPidRow: View {
    @Binding var waitPid: Int

    /// Builds the PID field and its helper text.
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Wait for PID (-w)")
                Spacer()
                TextField("0", value: $waitPid, format: .number)
                    .frame(width: 80)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            SettingHelpText(text: "Keeps the assertion while the specified process ID is running. Set 0 to disable.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Standard caption styling with line wrapping enabled.
private struct SettingHelpText: View {
    let text: String

    /// Builds a secondary caption that wraps within the window width.
    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
