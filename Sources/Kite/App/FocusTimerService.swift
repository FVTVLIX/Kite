import Foundation

/// Lightweight Focus / Pomodoro countdown timer integrated with the Kite Notch Media tab
/// and compact idle Dynamic Island wings.
@MainActor
public final class FocusTimerService: ObservableObject {
    @Published public private(set) var totalSeconds: Int = 0
    @Published public private(set) var remainingSeconds: Int = 0
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var label: String = "Focus"

    public var onTimerCompleted: ((String) -> Void)?

    private var timer: Timer?

    public init() {}

    public var isActive: Bool {
        remainingSeconds > 0 && isRunning
    }

    public var isPaused: Bool {
        remainingSeconds > 0 && !isRunning
    }

    public var formattedRemaining: String {
        let clamped = max(0, remainingSeconds)
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, 1.0 - (Double(remainingSeconds) / Double(totalSeconds))))
    }

    public func start(minutes: Int, label: String = "Focus") {
        let safeMinutes = max(1, minutes)
        stopTimerLoop()
        self.label = label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Focus" : label
        totalSeconds = safeMinutes * 60
        remainingSeconds = totalSeconds
        isRunning = true
        startTimerLoop()
    }

    public func togglePauseResume() {
        guard remainingSeconds > 0 else { return }
        if isRunning {
            isRunning = false
            stopTimerLoop()
        } else {
            isRunning = true
            startTimerLoop()
        }
    }

    public func reset() {
        stopTimerLoop()
        isRunning = false
        totalSeconds = 0
        remainingSeconds = 0
    }

    /// Advances the countdown by 1 second. Exposed cleanly for deterministic unit testing.
    public func tick() {
        guard isRunning, remainingSeconds > 0 else { return }
        remainingSeconds -= 1
        if remainingSeconds <= 0 {
            remainingSeconds = 0
            isRunning = false
            stopTimerLoop()
            onTimerCompleted?(label)
        }
    }

    private func startTimerLoop() {
        stopTimerLoop()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
    }

    private func stopTimerLoop() {
        timer?.invalidate()
        timer = nil
    }
}
