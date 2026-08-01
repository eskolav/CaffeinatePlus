import Foundation
import Testing
@testable import CaffeinatePlus

// MARK: - WatchdogSettings

private func makeWatchdogSettings(
    watchSpotlight: Bool = true,
    watchMedia: Bool = true,
    extraTargets: [String] = []
) -> WatchdogSettings {
    WatchdogSettings(
        pollInterval: 30,
        cpuThreshold: 50,
        watchSpotlight: watchSpotlight,
        watchMedia: watchMedia,
        manageSpotlightIndexing: false,
        action: .kill,
        logRetentionDays: 7,
        extraTargets: extraTargets
    )
}

@Suite struct WatchdogSettingsTests {
    @Test func parseExtraTargetsTrimsAndDropsEmpties() {
        #expect(WatchdogSettings.parseExtraTargets(" burncpu.sh , yes,, foo ") == ["burncpu.sh", "yes", "foo"])
        #expect(WatchdogSettings.parseExtraTargets("") == [])
        #expect(WatchdogSettings.parseExtraTargets(" , ") == [])
    }

    @Test func targetProcessNamesIncludeGroupsAndExtras() {
        let all = makeWatchdogSettings(extraTargets: ["custom"])
        #expect(all.targetProcessNames == [
            "mdworker_shared", "mdworker", "photoanalysisd", "mediaanalysisd", "mediaanalysisd-access", "custom",
        ])

        let none = makeWatchdogSettings(watchSpotlight: false, watchMedia: false)
        #expect(none.targetProcessNames.isEmpty)
        #expect(!none.hasAnyTarget)
        #expect(makeWatchdogSettings(watchSpotlight: false, watchMedia: false, extraTargets: ["x"]).hasAnyTarget)
    }
}

// MARK: - BackoffTracker

@Suite struct BackoffTrackerTests {
    private let base = Date(timeIntervalSince1970: 1_000_000)

    @Test func backoffStartsAtLimitWithinWindow() {
        var tracker = BackoffTracker(limit: 5, window: 600, duration: 1800)
        for i in 0..<4 {
            let started = tracker.recordKill("mdworker", at: base.addingTimeInterval(Double(i)))
            #expect(!started)
        }
        let started = tracker.recordKill("mdworker", at: base.addingTimeInterval(4))
        #expect(started)
        #expect(tracker.isBackingOff("mdworker", at: base.addingTimeInterval(5)))
        #expect(tracker.activeNames == ["mdworker"])
    }

    @Test func killsOutsideWindowDoNotAccumulate() {
        var tracker = BackoffTracker(limit: 5, window: 600, duration: 1800)
        for i in 0..<4 {
            let started = tracker.recordKill("mdworker", at: base.addingTimeInterval(Double(i)))
            #expect(!started)
        }
        let started = tracker.recordKill("mdworker", at: base.addingTimeInterval(700))
        #expect(!started)
        #expect(!tracker.isBackingOff("mdworker", at: base.addingTimeInterval(701)))
    }

    @Test func expireEndsBackoffAfterDuration() {
        var tracker = BackoffTracker(limit: 1, window: 600, duration: 1800)
        let started = tracker.recordKill("photoanalysisd", at: base)
        #expect(started)
        let endedEarly = tracker.expire(at: base.addingTimeInterval(60))
        #expect(endedEarly == [])
        #expect(tracker.isBackingOff("photoanalysisd", at: base.addingTimeInterval(60)))

        let ended = tracker.expire(at: base.addingTimeInterval(1801))
        #expect(ended == ["photoanalysisd"])
        #expect(!tracker.isBackingOff("photoanalysisd", at: base.addingTimeInterval(1801)))
        #expect(tracker.activeNames.isEmpty)
    }

    @Test func namesAreTrackedIndependently() {
        var tracker = BackoffTracker(limit: 2, window: 600, duration: 1800)
        let firstA = tracker.recordKill("a", at: base)
        let firstB = tracker.recordKill("b", at: base)
        let secondA = tracker.recordKill("a", at: base.addingTimeInterval(1))
        #expect(!firstA)
        #expect(!firstB)
        #expect(secondA)
        #expect(tracker.isBackingOff("a", at: base.addingTimeInterval(2)))
        #expect(!tracker.isBackingOff("b", at: base.addingTimeInterval(2)))
    }
}

// MARK: - WatchdogEventLog

@Suite struct WatchdogEventLogTests {
    private func withTempDir(_ body: (URL) -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaffeinatePlusTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        body(dir)
    }

    @Test func appendAndRecentEventsNewestFirst() throws {
        try withTempDir { dir in
            let log = WatchdogEventLog(directory: dir)
            // Recent dates: the append path may auto-prune old entries.
            let base = Date().addingTimeInterval(-60)
            log.append(WatchdogEvent(action: .sigterm, pid: 1, processName: "a", date: base), retentionDays: 7)
            log.append(WatchdogEvent(action: .sigkill, pid: 2, processName: "b", date: base.addingTimeInterval(1)), retentionDays: 7)

            let events = log.recentEvents(limit: 10)
            #expect(events.count == 2)
            #expect(events.first?.processName == "b")
            #expect(events.last?.processName == "a")
            #expect(log.recentEvents(limit: 1).count == 1)
        }
    }

    @Test func pruneRemovesOldEvents() throws {
        try withTempDir { dir in
            let log = WatchdogEventLog(directory: dir)
            let old = Date().addingTimeInterval(-10 * 24 * 3600)
            log.append(WatchdogEvent(action: .sigterm, processName: "old", date: old), retentionDays: 30)
            log.append(WatchdogEvent(action: .sigterm, processName: "new"), retentionDays: 30)

            log.prune(retentionDays: 7)
            #expect(log.recentEvents(limit: 10).map(\.processName) == ["new"])
        }
    }

    @Test func eventsSurviveReopen() throws {
        try withTempDir { dir in
            let first = WatchdogEventLog(directory: dir)
            first.append(WatchdogEvent(action: .throttle, pid: 9, processName: "x", cpuPercent: 80), retentionDays: 7)
            #expect(first.recentEvents(limit: 10).count == 1)

            let second = WatchdogEventLog(directory: dir)
            let events = second.recentEvents(limit: 10)
            #expect(events.count == 1)
            #expect(events.first?.pid == 9)
            #expect(events.first?.action == .throttle)
        }
    }
}

// MARK: - Power assertion mapping

private func makeCaffeinateSettings(
    display: Bool = false, idle: Bool = false, disk: Bool = false, system: Bool = false
) -> CaffeinateSettings {
    CaffeinateSettings(
        preventDisplaySleep: display,
        preventIdleSleep: idle,
        preventDiskSleep: disk,
        preventSystemSleep: system,
        userActivity: false,
        durationMinutes: 0,
        waitPid: 0
    )
}

@Suite struct PowerAssertionMappingTests {
    @Test @MainActor func assertionTypeMapping() {
        let all = PowerAssertionController.assertionTypes(
            for: makeCaffeinateSettings(display: true, idle: true, disk: true, system: true)
        )
        #expect(all.map(\.0) == [
            "PreventUserIdleDisplaySleep",
            "PreventUserIdleSystemSleep",
            "PreventDiskIdle",
            "PreventSystemSleep",
        ])

        #expect(PowerAssertionController.assertionTypes(for: makeCaffeinateSettings()).isEmpty)
        #expect(PowerAssertionController.assertionTypes(for: makeCaffeinateSettings(idle: true)).map(\.1) == ["Idle"])
    }
}
