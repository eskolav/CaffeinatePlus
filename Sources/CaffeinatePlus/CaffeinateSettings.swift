import Foundation

/// UserDefaults keys shared by AppKit and SwiftUI views.
enum SettingsKeys {
    static let preventDisplaySleep = "preventDisplaySleep"
    static let preventIdleSleep = "preventIdleSleep"
    static let preventDiskSleep = "preventDiskSleep"
    static let preventSystemSleep = "preventSystemSleep"
    static let userActivity = "userActivity"
    static let durationMinutes = "durationMinutes"
    static let waitPid = "waitPid"
}

/// Registers default values on launch to keep settings consistent.
enum SettingsDefaults {
    static func register() {
        UserDefaults.standard.register(defaults: [
            SettingsKeys.preventDisplaySleep: false,
            SettingsKeys.preventIdleSleep: true,
            SettingsKeys.preventDiskSleep: false,
            SettingsKeys.preventSystemSleep: false,
            SettingsKeys.userActivity: false,
            SettingsKeys.durationMinutes: 0,
            SettingsKeys.waitPid: 0
        ])
    }
}

/// Wraps the user's selected caffeinate options and formatting helpers.
struct CaffeinateSettings: Equatable {
    var preventDisplaySleep: Bool
    var preventIdleSleep: Bool
    var preventDiskSleep: Bool
    var preventSystemSleep: Bool
    var userActivity: Bool
    var durationMinutes: Int
    var waitPid: Int

    /// True when any assertion flag is enabled.
    var hasAnyFlag: Bool {
        !assertionNames.isEmpty
    }

    /// Builds the `caffeinate` arguments for the selected settings.
    var arguments: [String] {
        var args: [String] = []

        if preventDisplaySleep { args.append("-d") }
        if preventIdleSleep { args.append("-i") }
        if preventDiskSleep { args.append("-m") }
        if preventSystemSleep { args.append("-s") }
        if userActivity { args.append("-u") }

        if durationMinutes > 0 {
            args.append("-t")
            args.append(String(durationMinutes * 60))
        }

        if waitPid > 0 {
            args.append("-w")
            args.append(String(waitPid))
        }

        return args
    }

    /// Builds menu-friendly summary lines for the current settings.
    func summaryLines() -> [String] {
        let assertions = assertionNames
        var lines: [String] = []

        if assertions.isEmpty {
            lines.append("Assertions: Idle (default)")
        } else {
            let groups = assertions.chunked(into: 3)
            for (index, group) in groups.enumerated() {
                let prefix = index == 0 ? "Assertions: " : ""
                lines.append(prefix + group.joined(separator: ", "))
            }
        }

        if durationMinutes > 0 {
            lines.append("Duration: \(durationMinutes) min")
        }

        if waitPid > 0 {
            lines.append("Wait PID: \(waitPid)")
        }

        return lines
    }

    /// Returns the enabled assertion flag names in display order.
    private var assertionNames: [String] {
        [
            preventDisplaySleep ? "Display" : nil,
            preventIdleSleep ? "Idle" : nil,
            preventDiskSleep ? "Disk" : nil,
            preventSystemSleep ? "System" : nil,
            userActivity ? "User" : nil
        ].compactMap { $0 }
    }
}

private extension Array {
    /// Groups elements into chunks of a fixed size.
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var chunks: [[Element]] = []
        var index = startIndex
        while index < endIndex {
            let end = self.index(index, offsetBy: size, limitedBy: endIndex) ?? endIndex
            chunks.append(Array(self[index..<end]))
            index = end
        }
        return chunks
    }
}
