import Foundation
import AVFoundation

/// Detects brisk Chromebook "Magic Pointer"-style cursor wiggles (rapid back-and-forth
/// horizontal reversals) without triggering during normal mouse movement.
public struct CursorShakeDetector: Sendable {
    public var windowSeconds: TimeInterval
    public var minSwingDistance: Double
    public var requiredReversals: Int
    public var cooldownSeconds: TimeInterval

    private var lastX: Double?
    private var lastDirection: Int = 0 // -1 left, +1 right
    private var accumulatedSwing: Double = 0
    private var reversalTimes: [TimeInterval] = []
    private var lastTriggerTime: TimeInterval = -.infinity

    public init(
        windowSeconds: TimeInterval = 0.55,
        minSwingDistance: Double = 32,
        requiredReversals: Int = 4,
        cooldownSeconds: TimeInterval = 1.6
    ) {
        self.windowSeconds = windowSeconds
        self.minSwingDistance = minSwingDistance
        self.requiredReversals = requiredReversals
        self.cooldownSeconds = cooldownSeconds
    }

    public mutating func reset() {
        lastX = nil
        lastDirection = 0
        accumulatedSwing = 0
        reversalTimes.removeAll()
    }

    /// Feed horizontal cursor positions and monotonic timestamps. Returns `true` when a shake gesture fires.
    public mutating func record(x: Double, timestamp: TimeInterval) -> Bool {
        defer { lastX = x }
        guard let prevX = lastX else { return false }

        let dx = x - prevX
        guard abs(dx) > 1.0 else { return false }

        let dir = dx > 0 ? 1 : -1
        if dir == lastDirection || lastDirection == 0 {
            accumulatedSwing += abs(dx)
            lastDirection = dir
            return false
        }

        // Direction reversed — count only if the prior swing had meaningful travel
        if accumulatedSwing >= minSwingDistance {
            reversalTimes.append(timestamp)
            reversalTimes.removeAll { timestamp - $0 > windowSeconds }

            if reversalTimes.count >= requiredReversals,
               timestamp - lastTriggerTime >= cooldownSeconds {
                lastTriggerTime = timestamp
                reversalTimes.removeAll()
                accumulatedSwing = 0
                lastDirection = dir
                return true
            }
        }

        accumulatedSwing = abs(dx)
        lastDirection = dir
        return false
    }
}

/// Optional natural spoken readback for Guide & Computer Use responses when the user wants
/// Chromebook-style "talk back" audio even outside a Live Voice WebSocket session.
@MainActor
public final class SpeechTalkBackEngine: NSObject, @preconcurrency AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    public var onSpeakingChanged: ((Bool) -> Void)?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public var isSpeaking: Bool {
        synthesizer.isSpeaking
    }

    public func speak(_ text: String) {
        let clean = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: String(clean.prefix(600)))
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        utterance.pitchMultiplier = 1.02
        synthesizer.speak(utterance)
        onSpeakingChanged?(true)
    }

    public func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        onSpeakingChanged?(false)
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onSpeakingChanged?(false)
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onSpeakingChanged?(false)
    }
}
