import Foundation

/// Manages a single `caffeinate` process and exposes its state to the UI.
@MainActor
final class CaffeinateController: ObservableObject {
    /// True while the caffeinate process is running.
    @Published private(set) var isActive = false
    /// The most recent settings used to start the process.
    @Published private(set) var lastSettings: CaffeinateSettings?
    /// A user-facing error string from the last start attempt.
    @Published var lastError: String?

    /// Notifies AppKit when state changes so the menu can refresh.
    var onStateChange: (() -> Void)?

    private var process: Process?

    /// Starts caffeinate with the provided settings.
    func start(with settings: CaffeinateSettings) {
        stop()
        lastError = nil

        guard settings.hasAnyFlag else {
            lastError = "Select at least one assertion flag."
            notifyStateChange()
            return
        }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        task.arguments = settings.arguments

        do {
            try task.run()
        } catch {
            lastError = "Failed to start caffeinate: \(error.localizedDescription)"
            notifyStateChange()
            return
        }

        task.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                self?.handleTermination(for: task)
            }
        }

        process = task
        isActive = true
        lastSettings = settings
        notifyStateChange()
    }

    /// Stops the active caffeinate process, if any.
    func stop() {
        if let task = process, task.isRunning {
            task.terminate()
        }
        process = nil
        isActive = false
        notifyStateChange()
    }

    /// Resets state after the underlying process exits.
    private func handleTermination(for task: Process) {
        guard process === task else {
            return
        }
        isActive = false
        process = nil
        notifyStateChange()
    }

    /// Centralizes state change notifications.
    private func notifyStateChange() {
        onStateChange?()
    }
}

/// The controller is confined to the main actor but must be captured by a @Sendable closure.
extension CaffeinateController: @unchecked Sendable {}
