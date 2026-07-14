import Darwin
import Foundation

/// Monitors named macOS background processes and enforces a CPU limit on them,
/// either by killing (SIGTERM, then SIGKILL) or by throttling to the
/// background QoS band. All actions are written to a persistent event log.
@MainActor
final class WatchdogController: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var lastSettings: WatchdogSettings?
    @Published private(set) var totalActionCount = 0
    @Published private(set) var lastAction: String?
    @Published var lastError: String?
    /// Target names currently paused because of a kill/respawn loop.
    @Published private(set) var backoffNames: [String] = []
    /// Menu-facing note about the Spotlight indexing state.
    @Published private(set) var spotlightNote: String?

    let eventLog = WatchdogEventLog()
    var onStateChange: (() -> Void)?

    private let sampler = ProcessSampler()
    private var pollTimer: DispatchSourceTimer?
    /// Consecutive over-threshold samples per PID.
    private var streaks: [pid_t: Int] = [:]
    private var throttledPids: [pid_t: ThrottledProcess] = [:]
    private var backoff = BackoffTracker(
        limit: WatchdogController.backoffKillLimit,
        window: WatchdogController.backoffWindow,
        duration: WatchdogController.backoffDuration
    )
    private var spotlightOpInFlight = false

    private struct ThrottledProcess {
        let name: String
        let startTime: UInt64
        var reportedCalm = false
    }

    private static let samplesToTrigger = 2
    private static let killGraceSeconds = 5
    private static let backoffKillLimit = 5
    private static let backoffWindow: TimeInterval = 10 * 60
    private static let backoffDuration: TimeInterval = 30 * 60

    /// setpriority() constants from sys/resource.h that are C macros
    /// and therefore not imported into Swift.
    private static let prioDarwinProcess: Int32 = 4
    private static let prioDarwinBG: Int32 = 0x1000

    // MARK: - Lifecycle

    func start(with settings: WatchdogSettings) {
        stopMonitoring()
        lastError = nil
        totalActionCount = 0
        lastAction = nil
        lastSettings = settings
        eventLog.prune(retentionDays: settings.logRetentionDays)

        if settings.manageSpotlightIndexing {
            disableSpotlightIfNeeded()
        }

        startTimer(intervalSeconds: settings.pollInterval)
        isActive = true
        notifyStateChange()
    }

    /// Full stop: also restores Spotlight indexing if this app disabled it.
    func stop() {
        stopMonitoring()
        restoreSpotlightIfOwned()
        isActive = false
        notifyStateChange()
    }

    /// Applies changed settings without cycling the Spotlight state.
    func updateSettingsIfNeeded(_ newSettings: WatchdogSettings) {
        guard isActive, let oldSettings = lastSettings, newSettings != oldSettings else { return }
        lastSettings = newSettings

        if oldSettings.pollInterval != newSettings.pollInterval {
            startTimer(intervalSeconds: newSettings.pollInterval)
        }
        if oldSettings.action == .throttle && newSettings.action == .kill {
            unthrottleAll(reason: "action changed to kill")
        }
        if oldSettings.logRetentionDays != newSettings.logRetentionDays {
            eventLog.prune(retentionDays: newSettings.logRetentionDays)
        }
        if !oldSettings.manageSpotlightIndexing && newSettings.manageSpotlightIndexing {
            disableSpotlightIfNeeded()
        } else if oldSettings.manageSpotlightIndexing && !newSettings.manageSpotlightIndexing {
            restoreSpotlightIfOwned()
        }
        notifyStateChange()
    }

    /// Stops monitoring and enforcement but leaves Spotlight state alone,
    /// so a restart does not cycle indexing (and its admin prompt).
    private func stopMonitoring() {
        pollTimer?.cancel()
        pollTimer = nil
        unthrottleAll(reason: "watchdog stopped")
        streaks.removeAll()
        backoff.reset()
        backoffNames = []
        sampler.reset()
    }

    /// Cleans up before app termination: un-throttles processes and restores
    /// Spotlight indexing if owned, then calls the completion.
    func prepareForTermination(completion: @escaping @Sendable () -> Void) {
        stopMonitoring()
        isActive = false
        restoreSpotlightIfOwned(completion: completion)
    }

    /// True when quitting must first restore the Spotlight indexing state.
    var needsSpotlightRestoreOnQuit: Bool {
        spotlightOwned
    }

    /// Surfaces a leftover app-owned Spotlight disable from a previous run
    /// (e.g. after a crash). Never prompts for admin rights at launch.
    func reconcileSpotlightAtLaunch(watchdogStartsNow: Bool, managingEnabled: Bool) {
        guard spotlightOwned else { return }
        if watchdogStartsNow && managingEnabled {
            spotlightNote = "Spotlight indexing: disabled by Caffeinate+"
        } else {
            spotlightNote = "Spotlight indexing was left disabled by Caffeinate+ — start and stop the watchdog with managing enabled to restore it"
        }
        notifyStateChange()
    }

    // MARK: - Polling

    private func startTimer(intervalSeconds: Int) {
        pollTimer?.cancel()
        let interval = max(10, intervalSeconds)
        // A dispatch timer on the main queue keeps firing while the status
        // menu is open, unlike a default-mode run loop Timer.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(interval), leeway: .seconds(1))
        timer.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.poll()
            }
        }
        timer.resume()
        pollTimer = timer
    }

    private func poll() {
        guard isActive, let settings = lastSettings else { return }
        let targets = Set(settings.targetProcessNames)
        guard !targets.isEmpty else { return }

        // Sampling uses direct libproc syscalls and completes in well under a
        // millisecond, so it is safe on the main actor.
        let samples = sampler.sample(targets: targets)
        let threshold = Double(settings.cpuThreshold)

        for name in backoff.expire() {
            logEvent(WatchdogEvent(action: .backoffEnd, processName: name))
        }
        updateBackoffNames()

        let alivePids = Set(samples.map(\.pid))
        streaks = streaks.filter { alivePids.contains($0.key) }
        for (pid, process) in throttledPids where !alivePids.contains(pid) {
            throttledPids.removeValue(forKey: pid)
            logEvent(WatchdogEvent(action: .unthrottle, pid: pid, processName: process.name,
                                   detail: "process exited"))
        }

        for sample in samples {
            guard let cpu = sample.cpuPercent else { continue }
            if cpu > threshold {
                let streak = streaks[sample.pid, default: 0] + 1
                streaks[sample.pid] = streak
                if streak >= Self.samplesToTrigger {
                    enforce(on: sample, cpu: cpu, settings: settings)
                }
            } else {
                streaks[sample.pid] = 0
                if var process = throttledPids[sample.pid], !process.reportedCalm {
                    process.reportedCalm = true
                    throttledPids[sample.pid] = process
                    logEvent(WatchdogEvent(action: .calmed, pid: sample.pid, processName: sample.name,
                                           cpuPercent: cpu, detail: "below threshold while throttled"))
                }
            }
        }
    }

    // MARK: - Enforcement

    private func enforce(on sample: ProcessCPUSample, cpu: Double, settings: WatchdogSettings) {
        if backoff.isBackingOff(sample.name) {
            return
        }
        switch settings.action {
        case .kill:
            terminate(sample, cpu: cpu)
        case .throttle:
            throttle(sample, cpu: cpu)
        }
    }

    private func terminate(_ sample: ProcessCPUSample, cpu: Double) {
        guard sampler.isSameProcess(pid: sample.pid, startTime: sample.startTime) else { return }
        guard Darwin.kill(sample.pid, SIGTERM) == 0 else {
            lastError = "Failed to signal \(sample.name) (pid \(sample.pid))"
            notifyStateChange()
            return
        }
        streaks.removeValue(forKey: sample.pid)
        totalActionCount += 1
        lastAction = "Terminated \(sample.name)"
        logEvent(WatchdogEvent(action: .sigterm, pid: sample.pid, processName: sample.name, cpuPercent: cpu))
        recordKillForBackoff(sample.name)

        let pid = sample.pid
        let startTime = sample.startTime
        let name = sample.name
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.killGraceSeconds))
            self?.escalateIfStillRunning(pid: pid, startTime: startTime, name: name)
        }
    }

    private func escalateIfStillRunning(pid: pid_t, startTime: UInt64, name: String) {
        guard isActive else { return }
        // Re-verify identity so a reused PID is never SIGKILLed.
        guard sampler.isSameProcess(pid: pid, startTime: startTime) else { return }
        if Darwin.kill(pid, SIGKILL) == 0 {
            lastAction = "Killed \(name)"
            logEvent(WatchdogEvent(action: .sigkill, pid: pid, processName: name,
                                   detail: "did not exit within \(Self.killGraceSeconds)s of SIGTERM"))
        }
    }

    private func throttle(_ sample: ProcessCPUSample, cpu: Double) {
        guard throttledPids[sample.pid] == nil else { return }
        guard sampler.isSameProcess(pid: sample.pid, startTime: sample.startTime) else { return }
        guard setpriority(Self.prioDarwinProcess, id_t(sample.pid), Self.prioDarwinBG) == 0 else {
            lastError = "Failed to throttle \(sample.name) (pid \(sample.pid))"
            notifyStateChange()
            return
        }
        streaks.removeValue(forKey: sample.pid)
        throttledPids[sample.pid] = ThrottledProcess(name: sample.name, startTime: sample.startTime)
        totalActionCount += 1
        lastAction = "Throttled \(sample.name)"
        logEvent(WatchdogEvent(action: .throttle, pid: sample.pid, processName: sample.name, cpuPercent: cpu))
    }

    private func unthrottleAll(reason: String) {
        for (pid, process) in throttledPids {
            guard sampler.isSameProcess(pid: pid, startTime: process.startTime) else { continue }
            if setpriority(Self.prioDarwinProcess, id_t(pid), 0) == 0 {
                logEvent(WatchdogEvent(action: .unthrottle, pid: pid, processName: process.name,
                                       detail: reason))
            }
        }
        throttledPids.removeAll()
    }

    private func recordKillForBackoff(_ name: String) {
        if backoff.recordKill(name) {
            logEvent(WatchdogEvent(action: .backoffStart, processName: name,
                                   detail: "\(Self.backoffKillLimit) kills in \(Int(Self.backoffWindow / 60)) min — pausing enforcement for \(Int(Self.backoffDuration / 60)) min"))
        }
        updateBackoffNames()
    }

    private func updateBackoffNames() {
        let names = backoff.activeNames
        if names != backoffNames {
            backoffNames = names
        }
    }

    // MARK: - Spotlight management

    /// True while Spotlight indexing is disabled by this app. Persisted so a
    /// crash cannot silently leave indexing off with no record.
    private var spotlightOwned: Bool {
        get { UserDefaults.standard.bool(forKey: WatchdogKeys.spotlightDisabledByApp) }
        set { UserDefaults.standard.set(newValue, forKey: WatchdogKeys.spotlightDisabledByApp) }
    }

    private func disableSpotlightIfNeeded() {
        guard !spotlightOpInFlight else { return }
        if spotlightOwned {
            spotlightNote = "Spotlight indexing: disabled by Caffeinate+"
            notifyStateChange()
            return
        }
        spotlightOpInFlight = true
        checkSpotlightDisabled { [weak self] alreadyDisabled in
            Task { @MainActor in
                guard let self else { return }
                if alreadyDisabled {
                    // The user (or something else) disabled indexing — never
                    // claim ownership of a state we did not create.
                    self.spotlightOpInFlight = false
                    self.spotlightNote = "Spotlight indexing already disabled (not managed by Caffeinate+)"
                    self.notifyStateChange()
                    return
                }
                self.runAdminShell("mdutil -a -i off") { success, errorMessage in
                    Task { @MainActor in
                        self.spotlightOpInFlight = false
                        if success {
                            self.spotlightOwned = true
                            self.spotlightNote = "Spotlight indexing: disabled by Caffeinate+"
                            self.logEvent(WatchdogEvent(action: .spotlightOff))
                        } else {
                            self.lastError = "Spotlight disable failed: \(errorMessage ?? "authentication cancelled")"
                        }
                        self.notifyStateChange()
                    }
                }
            }
        }
    }

    private func restoreSpotlightIfOwned(completion: (@Sendable () -> Void)? = nil) {
        guard spotlightOwned, !spotlightOpInFlight else {
            completion?()
            return
        }
        spotlightOpInFlight = true
        runAdminShell("mdutil -a -i on") { [weak self] success, errorMessage in
            Task { @MainActor in
                defer { completion?() }
                guard let self else { return }
                self.spotlightOpInFlight = false
                if success {
                    self.spotlightOwned = false
                    self.spotlightNote = nil
                    self.logEvent(WatchdogEvent(action: .spotlightOn))
                } else {
                    // Keep ownership so the restore is retried later.
                    self.lastError = "Spotlight re-enable failed: \(errorMessage ?? "authentication cancelled") — will retry on next stop"
                }
                self.notifyStateChange()
            }
        }
    }

    /// Runs `mdutil -s /` and reports whether indexing is currently disabled.
    private func checkSpotlightDisabled(completion: @escaping @Sendable (Bool) -> Void) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/mdutil")
        task.arguments = ["-s", "/"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { _ in
            // The status output is tiny, so it fits the pipe buffer and can be
            // read safely after termination.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8) ?? ""
            completion(text.localizedCaseInsensitiveContains("disabled"))
        }
        do {
            try task.run()
        } catch {
            task.terminationHandler = nil
            completion(false)
        }
    }

    private func runAdminShell(_ shellCommand: String, completion: @escaping @Sendable (Bool, String?) -> Void) {
        let script = "do shell script \"\(shellCommand)\" with administrator privileges"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", script]
        task.standardOutput = FileHandle.nullDevice
        let errPipe = Pipe()
        task.standardError = errPipe

        task.terminationHandler = { process in
            let success = process.terminationStatus == 0
            var errorMessage: String?
            if !success {
                let data = errPipe.fileHandleForReading.readDataToEndOfFile()
                errorMessage = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            completion(success, errorMessage)
        }
        do {
            try task.run()
        } catch {
            task.terminationHandler = nil
            completion(false, error.localizedDescription)
        }
    }

    // MARK: - Notifications

    private func logEvent(_ event: WatchdogEvent) {
        eventLog.append(event, retentionDays: lastSettings?.logRetentionDays ?? 7)
        notifyStateChange()
    }

    private func notifyStateChange() {
        onStateChange?()
    }
}

/// The controller is confined to the main actor but must be captured by @Sendable closures.
extension WatchdogController: @unchecked Sendable {}
