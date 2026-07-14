import Foundation

/// UserDefaults keys for the host watchdog feature.
enum WatchdogKeys {
    static let enabled = "watchdogEnabled"
    static let pollInterval = "watchdogPollInterval"
    static let cpuThreshold = "watchdogCPUThreshold"
    static let watchSpotlight = "watchdogWatchSpotlight"
    static let watchMedia = "watchdogWatchMedia"
    static let manageSpotlightIndexing = "watchdogManageSpotlightIndexing"
    static let action = "watchdogAction"
    static let logRetentionDays = "watchdogLogRetentionDays"
    /// Hidden power-user key: comma-separated extra process names to watch.
    static let extraTargets = "watchdogExtraTargets"
    /// True while Spotlight indexing is disabled *by this app* (not the user).
    /// Persisted so a crash cannot silently leave indexing off.
    static let spotlightDisabledByApp = "watchdogSpotlightDisabledByApp"
}

/// Registers default values for the watchdog on launch.
enum WatchdogDefaults {
    static func register() {
        UserDefaults.standard.register(defaults: [
            // Killing processes and disabling Spotlight are opt-in.
            WatchdogKeys.enabled: false,
            WatchdogKeys.pollInterval: 30,
            WatchdogKeys.cpuThreshold: 50,
            WatchdogKeys.watchSpotlight: true,
            WatchdogKeys.watchMedia: true,
            WatchdogKeys.manageSpotlightIndexing: false,
            WatchdogKeys.action: WatchdogAction.kill.rawValue,
            WatchdogKeys.logRetentionDays: 7,
            WatchdogKeys.extraTargets: "",
        ])
    }
}

/// What the watchdog does to a process that stays above the CPU threshold.
enum WatchdogAction: String, Sendable {
    /// SIGTERM first, SIGKILL after a grace period if still running.
    case kill
    /// Move the process to the background QoS band (like `taskpolicy -b`).
    case throttle
}

/// Wraps the user's watchdog options and formatting helpers.
struct WatchdogSettings: Equatable, Sendable {
    var pollInterval: Int
    var cpuThreshold: Int
    var watchSpotlight: Bool
    var watchMedia: Bool
    var manageSpotlightIndexing: Bool
    var action: WatchdogAction
    var logRetentionDays: Int
    var extraTargets: [String]

    var hasAnyTarget: Bool {
        watchSpotlight || watchMedia || !extraTargets.isEmpty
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
        names.append(contentsOf: extraTargets)
        return names
    }

    /// Parses the comma-separated hidden extra-targets default.
    static func parseExtraTargets(_ raw: String) -> [String] {
        raw.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Builds menu-friendly summary lines for the current watchdog state.
    func summaryLines() -> [String] {
        var lines: [String] = []
        lines.append("Poll: every \(pollInterval)s, CPU > \(cpuThreshold)%")
        let actionText = action == .kill ? "Kill (SIGTERM, then SIGKILL)" : "Throttle (background priority)"
        lines.append("Action: \(actionText)")
        var groups: [String] = []
        if watchSpotlight { groups.append("Spotlight") }
        if watchMedia { groups.append("Photos/Media") }
        if !extraTargets.isEmpty { groups.append("Custom (\(extraTargets.count))") }
        if !groups.isEmpty {
            lines.append("Watching: " + groups.joined(separator: ", "))
        }
        if manageSpotlightIndexing {
            lines.append("Spotlight indexing: managed")
        }
        return lines
    }
}
