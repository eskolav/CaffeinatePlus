import Foundation
import os

/// One logged watchdog action.
struct WatchdogEvent: Codable, Sendable {
    enum Action: String, Codable, Sendable {
        case sigterm
        case sigkill
        case throttle
        case unthrottle
        case calmed
        case backoffStart
        case backoffEnd
        case spotlightOff
        case spotlightOn
    }

    let date: Date
    let action: Action
    let pid: Int32?
    let processName: String?
    let cpuPercent: Double?
    let detail: String?

    init(action: Action, pid: Int32? = nil, processName: String? = nil,
         cpuPercent: Double? = nil, detail: String? = nil, date: Date = Date()) {
        self.date = date
        self.action = action
        self.pid = pid
        self.processName = processName
        self.cpuPercent = cpuPercent
        self.detail = detail
    }

    /// One-line description for the settings window's history list.
    var displayText: String {
        var parts: [String] = [action.rawValue.uppercased()]
        if let processName {
            parts.append(processName)
        }
        if let pid {
            parts.append("(pid \(pid))")
        }
        if let cpuPercent {
            parts.append(String(format: "%.0f%%", cpuPercent))
        }
        if let detail {
            parts.append("— \(detail)")
        }
        return parts.joined(separator: " ")
    }
}

/// Persistent JSON Lines log of watchdog actions with day-based retention.
///
/// All file I/O happens on a private serial queue; the public API is safe to
/// call from the main actor.
final class WatchdogEventLog: @unchecked Sendable {
    let logFileURL: URL

    private let queue = DispatchQueue(label: "com.valtteri.caffeinateplus.eventlog", qos: .utility)
    private let logger = Logger(subsystem: "com.valtteri.caffeinateplus", category: "watchdog")
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    /// Guarded by `queue`.
    private var lastPrune: Date = .distantPast

    /// Creates a log stored in the given directory (created if missing).
    /// Defaults to ~/Library/Application Support/CaffeinatePlus.
    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CaffeinatePlus", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        logFileURL = dir.appendingPathComponent("watchdog-events.jsonl")

        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    /// Appends an event and mirrors it to the unified log. Prunes at most
    /// once per day as a side effect.
    func append(_ event: WatchdogEvent, retentionDays: Int) {
        logger.notice("\(event.displayText, privacy: .public)")
        queue.async { [self] in
            guard var line = try? encoder.encode(event) else { return }
            line.append(0x0A)
            if let handle = try? FileHandle(forWritingTo: logFileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
            } else {
                try? line.write(to: logFileURL)
            }
            if Date().timeIntervalSince(lastPrune) > 24 * 3600 {
                pruneLocked(retentionDays: retentionDays)
            }
        }
    }

    /// Removes events older than the retention window.
    func prune(retentionDays: Int) {
        queue.async { [self] in
            pruneLocked(retentionDays: retentionDays)
        }
    }

    /// Returns the most recent events, newest first.
    func recentEvents(limit: Int) -> [WatchdogEvent] {
        queue.sync {
            readAllLocked().suffix(limit).reversed()
        }
    }

    // MARK: - Queue-confined helpers

    private func readAllLocked() -> [WatchdogEvent] {
        guard let data = try? Data(contentsOf: logFileURL),
              let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            try? decoder.decode(WatchdogEvent.self, from: Data(line.utf8))
        }
    }

    private func pruneLocked(retentionDays: Int) {
        lastPrune = Date()
        let days = max(1, min(30, retentionDays))
        let cutoff = Date().addingTimeInterval(-Double(days) * 24 * 3600)
        let events = readAllLocked()
        let kept = events.filter { $0.date >= cutoff }
        guard kept.count != events.count else { return }

        var data = Data()
        for event in kept {
            guard let line = try? encoder.encode(event) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        try? data.write(to: logFileURL, options: .atomic)
    }
}
