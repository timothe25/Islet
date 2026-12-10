import AppKit
import Combine

/// A single countdown timer. Event-driven: one scheduled wake-up at the end date,
/// nothing ticks while the island is closed except the compact label's own TimelineView.
@MainActor
final class TimerService: ObservableObject {
    enum State: Equatable { case idle, running, paused }

    @Published private(set) var state: State = .idle
    /// Total length of the current countdown.
    @Published private(set) var duration: TimeInterval = 0
    /// Valid while running.
    @Published private(set) var endDate = Date()
    /// Valid while paused.
    @Published private(set) var pausedRemaining: TimeInterval = 0

    var onFinish: (() -> Void)?

    private var finishTask: Task<Void, Never>?

    static let presets: [TimeInterval] = [60, 3 * 60, 5 * 60, 10 * 60, 15 * 60, 25 * 60]

    var isActive: Bool { state != .idle }

    func remaining(at date: Date = Date()) -> TimeInterval {
        switch state {
        case .idle: 0
        case .running: max(endDate.timeIntervalSince(date), 0)
        case .paused: pausedRemaining
        }
    }

    func progress(at date: Date = Date()) -> Double {
        guard duration > 0 else { return 0 }
        return min(max(remaining(at: date) / duration, 0), 1)
    }

    func start(_ seconds: TimeInterval) {
        duration = seconds
        run(for: seconds)
    }

    /// Adds time to the running/paused countdown, or starts a new one.
    func add(_ seconds: TimeInterval) {
        switch state {
        case .idle:
            start(seconds)
        case .running:
            duration += seconds
            run(for: remaining() + seconds)
        case .paused:
            duration += seconds
            pausedRemaining += seconds
        }
    }

    func pause() {
        guard state == .running else { return }
        pausedRemaining = remaining()
        finishTask?.cancel()
        state = .paused
    }

    func resume() {
        guard state == .paused else { return }
        run(for: pausedRemaining)
    }

    func cancel() {
        finishTask?.cancel()
        state = .idle
        duration = 0
    }

    private func run(for seconds: TimeInterval) {
        endDate = Date().addingTimeInterval(seconds)
        state = .running
        finishTask?.cancel()
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.state == .running else { return }
            self.state = .idle
            self.duration = 0
            NSSound(named: "Glass")?.play()
            self.onFinish?()
        }
    }

    #if DEBUG
    func debugSetDuration(_ seconds: TimeInterval) { duration = seconds }
    #endif

    static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}
