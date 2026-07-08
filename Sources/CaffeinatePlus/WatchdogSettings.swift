import Foundation

/// UserDefaults keys for the host watchdog feature.
enum WatchdogKeys {
    static let enabled = "watchdogEnabled"
    static let pollInterval = "watchdogPollInterval"
    static let cpuThreshold = "watchdogCPUThreshold"
    static let watchSpotlight = "watchdogWatchSpotlight"
    static let watchMedia = "watchdogWatchMedia"
    static let manageSpotlightIndexing = "watchdogManageSpotlightIndexing"
}

/// Registers default values for the watchdog on launch.
enum WatchdogDefaults {
    static func register() {
        UserDefaults.standard.register(defaults: [
            WatchdogKeys.enabled: true,
            WatchdogKeys.pollInterval: 30,
            WatchdogKeys.cpuThreshold: 50,
            WatchdogKeys.watchSpotlight: true,
            WatchdogKeys.watchMedia: true,
            WatchdogKeys.manageSpotlightIndexing: true,
        ])
    }
}

/// Wraps the user's watchdog options and formatting helpers.
struct WatchdogSettings: Equatable {
    var enabled: Bool
    var pollInterval: Int
    var cpuThreshold: Int
    var watchSpotlight: Bool
    var watchMedia: Bool
    var manageSpotlightIndexing: Bool

    var hasAnyTarget: Bool {
        watchSpotlight || watchMedia
    }

    /// Returns the process names to monitor based on current settings.
    var targetProcessNames: [String] {
        var names: [String] = []
        if watchSpotlight {
            names.append(contentsOf: ["mdworker_shared", "mdworker"])
        }
        if watchMedia {
            names.append(contentsOf: ["photoanalysisd", "mediaanalysisd", "mediaanalysisd-access"])
        }
        return names
    }

    /// Builds menu-friendly summary lines for the current watchdog state.
    func summaryLines() -> [String] {
        var lines: [String] = []
        lines.append("Poll: every \(pollInterval)s, CPU > \(cpuThreshold)%")
        var groups: [String] = []
        if watchSpotlight { groups.append("Spotlight") }
        if watchMedia { groups.append("Photos/Media") }
        if !groups.isEmpty {
            lines.append("Watching: " + groups.joined(separator: ", "))
        }
        if manageSpotlightIndexing {
            lines.append("Spotlight indexing: managed")
        }
        return lines
    }
}
