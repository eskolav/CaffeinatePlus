import Foundation

/// Detects kill/respawn loops per target name and pauses enforcement.
///
/// When a name accumulates `limit` kills within `window`, it enters backoff
/// for `duration`; enforcement must be skipped while a name is backing off.
struct BackoffTracker {
    let limit: Int
    let window: TimeInterval
    let duration: TimeInterval

    private var killTimes: [String: [Date]] = [:]
    private var until: [String: Date] = [:]

    init(limit: Int, window: TimeInterval, duration: TimeInterval) {
        self.limit = limit
        self.window = window
        self.duration = duration
    }

    /// Names currently in backoff, sorted for stable display.
    var activeNames: [String] {
        until.keys.sorted()
    }

    func isBackingOff(_ name: String, at date: Date = Date()) -> Bool {
        guard let deadline = until[name] else { return false }
        return deadline > date
    }

    /// Records a kill; returns true when this kill starts a backoff.
    mutating func recordKill(_ name: String, at date: Date = Date()) -> Bool {
        var times = killTimes[name, default: []].filter {
            date.timeIntervalSince($0) < window
        }
        times.append(date)
        if times.count >= limit {
            killTimes[name] = []
            until[name] = date.addingTimeInterval(duration)
            return true
        }
        killTimes[name] = times
        return false
    }

    /// Removes expired backoffs and returns the names that just ended.
    mutating func expire(at date: Date = Date()) -> [String] {
        let ended = until.filter { $0.value <= date }.keys.sorted()
        for name in ended {
            until.removeValue(forKey: name)
        }
        return ended
    }

    mutating func reset() {
        killTimes.removeAll()
        until.removeAll()
    }
}
