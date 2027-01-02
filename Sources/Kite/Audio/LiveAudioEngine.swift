import Foundation
import AVFoundation

/// Full-duplex audio engine for the Gemini Live API:
/// - Captures microphone audio and resamples to 16kHz 16-bit mono PCM chunks
/// - Plays incoming 24kHz 16-bit mono PCM speech chunks from Gemini with instant barge-in flush
/// - Reports live normalized input/output audio amplitude (0...1) to animate the Gemini Sparkle Companion
public final class LiveAudioEngine: @unchecked Sendable {
    private let inputEngine = AVAudioEngine()
    private let outputEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()

    private let playbackFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 24_000,
        channels: 1,
        interleaved: true
    )!

    private let targetInputFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16_000,
        channels: 1,
        interleaved: true
    )!

    private var isCapturing = false
    private var isOutputRunning = false
    private let muteLock = NSLock()
    private var _isMuted = false

    public var isMuted: Bool {
        get {
            muteLock.lock()
            defer { muteLock.unlock() }
            return _isMuted
        }
        set {
            muteLock.lock()
            _isMuted = newValue
            muteLock.unlock()
            if newValue {
                onInputLevel?(0)
            }
        }
    }

    public var onAudioChunk: (@Sendable (Data) -> Void)?
    public var onInputLevel: (@Sendable (Float) -> Void)?
    public var onOutputLevel: (@Sendable (Float) -> Void)?

    public init() {}

    public static func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    public static func microphoneAuthorizationStatus() -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    public static func hasMicrophonePermission() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    // MARK: - Start / Stop

    public func start() throws {
        try startPlaybackIfNeeded()
        try startCaptureIfNeeded()
    }

    public func stop() {
        if isCapturing {
            inputEngine.inputNode.removeTap(onBus: 0)
            inputEngine.stop()
            isCapturing = false
        }
        flushPlayback()
        if isOutputRunning {
            outputEngine.stop()
            isOutputRunning = false
        }
        onInputLevel?(0)
        onOutputLevel?(0)
    }

    // MARK: - Playback (24kHz 16-bit Mono PCM from Gemini Live)

    public func enqueuePlaybackPCM24k(_ pcmData: Data) {
        guard !pcmData.isEmpty else { return }
        if !isOutputRunning {
            try? startPlaybackIfNeeded()
        }

        let frameCount = UInt32(pcmData.count / MemoryLayout<Int16>.size)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: frameCount) else {
            return
        }
        buffer.frameLength = frameCount

        pcmData.withUnsafeBytes { rawBuf in
            guard let src = rawBuf.baseAddress,
                  let dst = buffer.int16ChannelData?[0] else { return }
            memcpy(dst, src, pcmData.count)
        }

        let level = Self.computePCM16Level(pcmData)
        onOutputLevel?(level)

        if !playerNode.isPlaying {
            playerNode.play()
        }
        playerNode.scheduleBuffer(buffer) { [weak self] in
            self?.onOutputLevel?(0)
        }
    }

    /// Immediately clears queued Gemini speech when the user interrupts ("barge-in").
    public func flushPlayback() {
        playerNode.stop()
        if isOutputRunning {
            playerNode.play()
        }
        onOutputLevel?(0)
    }

    // MARK: - Private Setup

    private func startPlaybackIfNeeded() throws {
        guard !isOutputRunning else { return }
        if playerNode.engine == nil {
            outputEngine.attach(playerNode)
            outputEngine.connect(playerNode, to: outputEngine.mainMixerNode, format: playbackFormat)
        }
        outputEngine.prepare()
        try outputEngine.start()
        playerNode.play()
        isOutputRunning = true
    }

    private func startCaptureIfNeeded() throws {
        guard !isCapturing else { return }
        let inputNode = inputEngine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: hwFormat, to: targetInputFormat) else {
            return
        }

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: hwFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let ratio = self.targetInputFormat.sampleRate / hwFormat.sampleRate
            let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: self.targetInputFormat, frameCapacity: outCapacity) else {
                return
            }

            var consumed = false
            var error: NSError?
            let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, outBuffer.frameLength > 0,
                  let channelData = outBuffer.int16ChannelData?[0] else {
                return
            }

            let byteCount = Int(outBuffer.frameLength) * MemoryLayout<Int16>.size
            let chunk = Data(bytes: channelData, count: byteCount)
            if self.isMuted {
                self.onInputLevel?(0)
                return
            }
            let level = Self.computePCM16Level(chunk)
            self.onInputLevel?(level)
            self.onAudioChunk?(chunk)
        }

        inputEngine.prepare()
        try inputEngine.start()
        isCapturing = true
    }

    public static func computePCM16Level(_ data: Data) -> Float {
        let sampleCount = data.count / MemoryLayout<Int16>.size
        guard sampleCount > 0 else { return 0 }
        var sumSquares: Double = 0
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                let norm = Double(samples[i]) / Double(Int16.max)
                sumSquares += norm * norm
            }
        }
        let rms = sqrt(sumSquares / Double(sampleCount))
        return Float(min(1.0, rms * 4.5))
    }
}
