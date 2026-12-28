import Foundation
import AVFoundation
import Speech

public enum DictationError: LocalizedError {
    case speechPermissionDenied
    case microphonePermissionDenied
    case recognizerUnavailable

    public var errorDescription: String? {
        switch self {
        case .speechPermissionDenied:
            return "Speech Recognition permission is required for dictation. Enable Kite in System Settings → Privacy & Security → Speech Recognition."
        case .microphonePermissionDenied:
            return "Microphone permission is required for dictation."
        case .recognizerUnavailable:
            return "macOS Speech Recognizer is currently unavailable for your locale."
        }
    }
}

/// Live speech-to-text dictation engine backed by macOS `SFSpeechRecognizer` + `AVAudioEngine`.
/// Streams partial transcripts directly into the prompt field and auto-finishes cleanly after a brief pause.
@MainActor
public final class DictationEngine {
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var silenceTask: Task<Void, Never>?
    private var latestTranscript: String = ""
    private var isRunning = false

    public var onPartialTranscript: ((String) -> Void)?
    public var onAudioLevel: ((Double) -> Void)?
    public var onFinished: ((String) -> Void)?
    public var onError: ((Error) -> Void)?

    public init() {}

    public static func authorizationStatus() -> SFSpeechRecognizerAuthorizationStatus {
        SFSpeechRecognizer.authorizationStatus()
    }

    public static func hasSpeechPermission() -> Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    public static func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    public func start() async throws {
        stop(submitTranscript: false)

        if !LiveAudioEngine.hasMicrophonePermission() {
            let micGranted = await LiveAudioEngine.requestMicrophonePermission()
            guard micGranted else { throw DictationError.microphonePermissionDenied }
        }

        if !Self.hasSpeechPermission() {
            let speechGranted = await Self.requestSpeechPermission()
            guard speechGranted else { throw DictationError.speechPermissionDenied }
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else {
            throw DictationError.recognizerUnavailable
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = false
        }
        self.recognitionRequest = request
        self.latestTranscript = ""

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, weak request] buffer, _ in
            request?.append(buffer)
            let level = Self.computeBufferRMS(buffer)
            Task { @MainActor [weak self] in
                self?.onAudioLevel?(level)
            }
        }

        audioEngine.prepare()
        try audioEngine.start()
        isRunning = true

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }

                if let result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        self.latestTranscript = text
                        self.onPartialTranscript?(text)
                        self.scheduleAutoFinishAfterSilence()
                    }
                    if result.isFinal {
                        self.stop(submitTranscript: true)
                    }
                } else if let error {
                    // If we already captured spoken words before recognizer ended, submit cleanly
                    if !self.latestTranscript.isEmpty {
                        self.stop(submitTranscript: true)
                    } else {
                        self.stop(submitTranscript: false)
                        self.onError?(error)
                    }
                }
            }
        }
    }

    public func stop(submitTranscript: Bool) {
        silenceTask?.cancel()
        silenceTask = nil

        let captured = latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasRunning = isRunning
        isRunning = false

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        onAudioLevel?(0)

        if wasRunning && submitTranscript && !captured.isEmpty {
            latestTranscript = ""
            onFinished?(captured)
        } else {
            latestTranscript = ""
        }
    }

    private func scheduleAutoFinishAfterSilence() {
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_550_000_000)
            guard !Task.isCancelled else { return }
            self?.stop(submitTranscript: true)
        }
    }

    private nonisolated static func computeBufferRMS(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<frameLength {
            let s = channelData[i]
            sum += s * s
        }
        let rms = sqrt(sum / Float(frameLength))
        return Double(min(1.0, rms * 6.0))
    }
}
