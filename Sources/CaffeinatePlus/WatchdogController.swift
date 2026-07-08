import Darwin
import Foundation

/// Parsed row from `ps -eo pid,pcpu,user,comm`.
private struct PSEntry {
    let pid: pid_t
    let cpu: Double
    let user: String
    let comm: String
}

/// Monitors named macOS background processes and kills them when they exceed a CPU threshold.
@MainActor
final class WatchdogController: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var lastSettings: WatchdogSettings?
    @Published private(set) var totalKillCount: Int = 0
    @Published private(set) var lastAction: String?
    @Published var lastError: String?

    var onStateChange: (() -> Void)?

    private var pollTimer: Timer?
    private var spotlightWasDisabled = false

    // MARK: - Lifecycle

    func start(with settings: WatchdogSettings) {
        stop()
        lastError = nil
        totalKillCount = 0
        lastAction = nil
        lastSettings = settings

        if settings.manageSpotlightIndexing {
            disableSpotlightIfNeeded()
        }

        let interval = TimeInterval(max(10, settings.pollInterval))
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.poll()
            }
        }

        isActive = true
        notifyStateChange()
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil

        if spotlightWasDisabled {
            enableSpotlight()
        }

        isActive = false
        notifyStateChange()
    }

    func updateSettingsIfNeeded(_ newSettings: WatchdogSettings) {
        guard isActive else { return }
        let oldSettings = lastSettings
        lastSettings = newSettings

        if oldSettings?.pollInterval != newSettings.pollInterval {
            pollTimer?.invalidate()
            let interval = TimeInterval(max(10, newSettings.pollInterval))
            pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.poll()
                }
            }
        }

        if newSettings.manageSpotlightIndexing && !spotlightWasDisabled {
            disableSpotlightIfNeeded()
        } else if !newSettings.manageSpotlightIndexing && spotlightWasDisabled {
            enableSpotlight()
        }

        notifyStateChange()
    }

    // MARK: - Polling

    private func poll() {
        guard let settings = lastSettings, isActive else { return }
        let targets = settings.targetProcessNames
        guard !targets.isEmpty else { return }

        let threshold = Double(settings.cpuThreshold)
        let currentUser = Foundation.ProcessInfo.processInfo.userName

        guard let psOutput = runCommand("/bin/ps", arguments: ["-eo", "pid,pcpu,user,comm"]) else {
            lastError = "Failed to run ps"
            notifyStateChange()
            return
        }

        var killCount = 0
        var lastKilledName: String?

        let lines = psOutput.components(separatedBy: "\n").dropFirst()
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            guard let entry = parseProcessLine(trimmed) else { continue }

            let processName = (entry.comm as NSString).lastPathComponent
            guard targets.contains(processName) else { continue }
            guard entry.cpu > threshold else { continue }
            guard entry.user == currentUser else { continue }

            if Darwin.kill(entry.pid, SIGKILL) == 0 {
                killCount += 1
                lastKilledName = processName
            }
        }

        if killCount > 0 {
            totalKillCount += killCount
            if killCount == 1, let name = lastKilledName {
                lastAction = "Killed \(name)"
            } else {
                lastAction = "Killed \(killCount) processes"
            }
            lastError = nil
            notifyStateChange()
        }
    }

    private func parseProcessLine(_ line: String) -> PSEntry? {
        let scanner = Scanner(string: line)
        scanner.charactersToBeSkipped = .whitespaces

        guard let pid = scanner.scanInt32() else { return nil }
        guard let cpu = scanner.scanDouble() else { return nil }
        guard let user = scanner.scanUpToCharacters(from: .whitespaces) else { return nil }

        let remaining = String(line[scanner.currentIndex...]).trimmingCharacters(in: .whitespaces)
        guard !remaining.isEmpty else { return nil }

        return PSEntry(pid: pid, cpu: cpu, user: user, comm: remaining)
    }

    // MARK: - Shell helpers

    private func runCommand(_ path: String, arguments: [String]) -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice

        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Spotlight management

    private func disableSpotlightIfNeeded() {
        if let status = runCommand("/usr/bin/mdutil", arguments: ["-s", "/"]) {
            if status.contains("Indexing disabled") || status.contains("Indexing and searching are disabled") {
                spotlightWasDisabled = true
                return
            }
        }

        runAppleScriptWithAdmin("mdutil -a -i off") { [weak self] success, errorMessage in
            Task { @MainActor in
                if success {
                    self?.spotlightWasDisabled = true
                } else {
                    self?.lastError = "Spotlight: \(errorMessage ?? "authentication cancelled")"
                }
                self?.notifyStateChange()
            }
        }
    }

    private func enableSpotlight() {
        runAppleScriptWithAdmin("mdutil -a -i on") { [weak self] success, errorMessage in
            Task { @MainActor in
                self?.spotlightWasDisabled = false
                if !success {
                    self?.lastError = "Spotlight re-enable failed: \(errorMessage ?? "unknown")"
                }
                self?.notifyStateChange()
            }
        }
    }

    private func runAppleScriptWithAdmin(_ shellCommand: String, completion: @escaping @Sendable (Bool, String?) -> Void) {
        let script = "do shell script \"\(shellCommand)\" with administrator privileges"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", script]
        task.standardOutput = FileHandle.nullDevice

        let errPipe = Pipe()
        task.standardError = errPipe

        do {
            try task.run()
        } catch {
            completion(false, error.localizedDescription)
            return
        }

        task.terminationHandler = { process in
            let success = process.terminationStatus == 0
            var errorMsg: String?
            if !success {
                let data = errPipe.fileHandleForReading.readDataToEndOfFile()
                errorMsg = String(data: data, encoding: .utf8)
            }
            completion(success, errorMsg)
        }
    }

    // MARK: - Notifications

    private func notifyStateChange() {
        onStateChange?()
    }
}

extension WatchdogController: @unchecked Sendable {}
