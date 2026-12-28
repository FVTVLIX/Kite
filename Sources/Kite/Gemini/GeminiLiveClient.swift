import Foundation
import os

private let liveLogger = Logger(subsystem: "com.kiteapp.mac", category: "GeminiLive")

public enum GeminiLiveError: LocalizedError {
    case setupTimedOut
    case serverClosed(code: Int, reason: String)

    public var errorDescription: String? {
        switch self {
        case .setupTimedOut:
            return "Gemini Live handshake timed out. Check your Live Voice Model in Settings (click 'Load My Account Models')."
        case .serverClosed(let code, let reason):
            return reason.isEmpty
                ? "Gemini Live closed connection (code \(code)). Try picking a Live model via Settings → Load My Account Models."
                : "Gemini Live rejected session (\(code)): \(reason)"
        }
    }
}

/// Events emitted by the Gemini Live WebSocket session (`BidiGenerateContent`).
public enum GeminiLiveEvent: Sendable {
    case setupComplete
    case audioChunk(Data)       // 24kHz 16-bit mono PCM
    case textDelta(String)
    case inputTranscript(String)
    case outputTranscript(String)
    case interrupted
    case turnComplete
    case toolCalls([GeminiLiveToolCall])
    case disconnected(String?)
}

public struct GeminiLiveToolCall: Sendable, Equatable {
    public let id: String
    public let name: String
    public let args: [String: JSONValue]

    public init(id: String, name: String, args: [String: JSONValue]) {
        self.id = id
        self.name = name
        self.args = args
    }
}

/// Lightweight, Sendable JSON value wrapper for tool arguments and dynamic Gemini payloads.
public enum JSONValue: Equatable, Sendable, Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .number(let n): try container.encode(n)
        case .bool(let b): try container.encode(b)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var doubleValue: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    public var intValue: Int? {
        doubleValue.map { Int($0.rounded()) }
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    public var rawFoundationObject: Any {
        switch self {
        case .string(let s): return s
        case .number(let n): return n
        case .bool(let b): return b
        case .array(let a): return a.map(\.rawFoundationObject)
        case .object(let o): return o.mapValues(\.rawFoundationObject)
        case .null: return NSNull()
        }
    }

    public static func fromFoundation(_ value: Any) -> JSONValue {
        switch value {
        case let b as Bool:
            return .bool(b)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return .bool(n.boolValue)
            }
            return .number(n.doubleValue)
        case let s as String:
            return .string(s)
        case let arr as [Any]:
            return .array(arr.map(fromFoundation))
        case let dict as [String: Any]:
            return .object(dict.mapValues(fromFoundation))
        default:
            return .null
        }
    }
}

/// Pure Swift WebSocket client for Google's Gemini Multimodal Live API (`BidiGenerateContent`).
/// Streams 16kHz PCM audio + JPEG screen frames and receives real-time 24kHz PCM voice + async tool calls.
public final class GeminiLiveClient: NSObject, @unchecked Sendable {
    private let authManager: GoogleAuthManager
    private let session: URLSession
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var isSetupComplete = false
    private let setupLock = NSLock()
    private var setupContinuation: CheckedContinuation<Void, Error>?

    public var onEvent: (@Sendable (GeminiLiveEvent) -> Void)?

    public init(authManager: GoogleAuthManager) {
        self.authManager = authManager
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 3600
        self.session = URLSession(configuration: config)
        super.init()
    }

    // MARK: - Lifecycle

    public func connect(settings: AppSettings) async throws {
        disconnect()

        let credentials = try await authManager.credentials(for: settings)
        let request = try authManager.liveWebSocketRequest(credentials: credentials)
        let modelPath = authManager.liveModelResourcePath(model: settings.liveModel, credentials: credentials)

        liveLogger.info("Connecting Gemini Live WebSocket for model \(modelPath, privacy: .public)")

        let task = session.webSocketTask(with: request)
        self.webSocketTask = task
        self.isSetupComplete = false
        task.resume()

        let setupPayload = Self.buildSetupPayload(
            modelResourcePath: modelPath,
            voiceName: settings.voiceName
        )
        try await sendJSONDictionary(setupPayload, on: task)

        startReceiveLoop(for: task)

        // Wait up to 8 seconds for server `setupComplete` (or fail immediately if server closes with an error)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            setupLock.withLock {
                if isSetupComplete {
                    continuation.resume()
                } else {
                    setupContinuation = continuation
                }
            }

            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                self?.finishSetup(with: .failure(GeminiLiveError.setupTimedOut))
            }
        }
    }

    public func disconnect() {
        finishSetup(with: .failure(CancellationError()))
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        isSetupComplete = false
    }

    private func finishSetup(with result: Result<Void, Error>) {
        let cont: CheckedContinuation<Void, Error>? = setupLock.withLock {
            let c = setupContinuation
            setupContinuation = nil
            return c
        }
        guard let cont else { return }
        switch result {
        case .success:
            cont.resume()
        case .failure(let error):
            cont.resume(throwing: error)
        }
    }

    // MARK: - Outbound Streaming

    public func sendAudioChunk(_ pcm16kData: Data) {
        guard isSetupComplete, let task = webSocketTask else { return }
        let payload: [String: Any] = [
            "realtimeInput": [
                "mediaChunks": [
                    [
                        "mimeType": "audio/pcm;rate=16000",
                        "data": pcm16kData.base64EncodedString()
                    ]
                ]
            ]
        ]
        Task {
            try? await sendJSONDictionary(payload, on: task)
        }
    }

    public func sendScreenFrame(_ jpegData: Data) {
        guard isSetupComplete, let task = webSocketTask else { return }
        let payload: [String: Any] = [
            "realtimeInput": [
                "mediaChunks": [
                    [
                        "mimeType": "image/jpeg",
                        "data": jpegData.base64EncodedString()
                    ]
                ]
            ]
        ]
        Task {
            try? await sendJSONDictionary(payload, on: task)
        }
    }

    public func sendTextPrompt(_ text: String) async throws {
        guard let task = webSocketTask else { return }
        let payload: [String: Any] = [
            "clientContent": [
                "turns": [
                    [
                        "role": "user",
                        "parts": [["text": text]]
                    ]
                ],
                "turnComplete": true
            ]
        ]
        try await sendJSONDictionary(payload, on: task)
    }

    public func sendToolResponses(_ responses: [(id: String, name: String, output: [String: Any])]) async throws {
        guard let task = webSocketTask else { return }
        let payload = Self.buildToolResponsePayload(responses)
        try await sendJSONDictionary(payload, on: task)
    }

    // MARK: - Protocol Payload Builders (Unit-Tested)

    public static func buildSetupPayload(modelResourcePath: String, voiceName: String) -> [String: Any] {
        [
            "setup": [
                "model": modelResourcePath,
                "generationConfig": [
                    "responseModalities": ["AUDIO"],
                    "speechConfig": [
                        "voiceConfig": [
                            "prebuiltVoiceConfig": [
                                "voiceName": voiceName
                            ]
                        ]
                    ]
                ],
                "inputAudioTranscription": [:],
                "outputAudioTranscription": [:],
                "systemInstruction": [
                    "parts": [
                        [
                            "text": """
                            You are Kite, a real-time macOS desktop companion watching the user's screen live.
                            Be concise, natural, and immediately helpful like a live pair-pilot.
                            - When explaining where something is on screen, call `highlight_region` or `point_arrow` using normalized 0..1000 coordinates (top-left origin) so your animated Gemini sparkle glides over and points directly at it.
                            - When the user asks you to perform a quick single UI step, call `perform_desktop_action`.
                            - When the user asks you to complete a multi-step desktop workflow, call `run_computer_use_task` with a clear goal so the Computer Use agent can execute it step by step.
                            - Call `clear_annotations` once the user moves on.
                            Never fabricate coordinates you cannot see on screen.
                            """
                        ]
                    ]
                ],
                "tools": [
                    [
                        "functionDeclarations": liveToolDeclarations()
                    ]
                ]
            ]
        ]
    }

    public static func buildToolResponsePayload(_ responses: [(id: String, name: String, output: [String: Any])]) -> [String: Any] {
        let items: [[String: Any]] = responses.map { item in
            [
                "id": item.id,
                "name": item.name,
                "response": ["output": item.output]
            ]
        }
        return [
            "toolResponse": [
                "functionResponses": items
            ]
        ]
    }

    public static func liveToolDeclarations() -> [[String: Any]] {
        [
            [
                "name": "highlight_region",
                "description": "Draw a glowing on-screen callout box or circle around a UI element on the user's screen (normalized 0..1000 coordinates, top-left origin).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "x": ["type": "NUMBER", "description": "Left edge X (0..1000)"],
                        "y": ["type": "NUMBER", "description": "Top edge Y (0..1000)"],
                        "width": ["type": "NUMBER", "description": "Box width (0..1000)"],
                        "height": ["type": "NUMBER", "description": "Box height (0..1000)"],
                        "label": ["type": "STRING", "description": "Short caption shown next to the highlight"]
                    ],
                    "required": ["x", "y", "width", "height"]
                ]
            ],
            [
                "name": "point_arrow",
                "description": "Draw an animated on-screen arrow pointing to a specific button or element (normalized 0..1000 coordinates).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "from_x": ["type": "NUMBER"],
                        "from_y": ["type": "NUMBER"],
                        "to_x": ["type": "NUMBER"],
                        "to_y": ["type": "NUMBER"],
                        "label": ["type": "STRING"]
                    ],
                    "required": ["from_x", "from_y", "to_x", "to_y"]
                ]
            ],
            [
                "name": "clear_annotations",
                "description": "Remove all active on-screen callouts and arrows.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [:]
                ]
            ],
            [
                "name": "perform_desktop_action",
                "description": "Execute a single immediate desktop UI action (click, double_click, right_click, type_text, press_key, scroll) on the user's Mac.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "action": [
                            "type": "STRING",
                            "description": "One of: click, double_click, right_click, type_text, press_key, scroll"
                        ],
                        "x": ["type": "NUMBER", "description": "Normalized X (0..1000)"],
                        "y": ["type": "NUMBER", "description": "Normalized Y (0..1000)"],
                        "text": ["type": "STRING", "description": "Text to type for type_text"],
                        "press_enter": ["type": "BOOLEAN", "description": "Whether to press Return after typing"],
                        "keys": [
                            "type": "ARRAY",
                            "items": ["type": "STRING"],
                            "description": "Key combination like [\"cmd\", \"c\"] or [\"return\"]"
                        ],
                        "delta_y": ["type": "INTEGER", "description": "Vertical scroll lines (negative = scroll down)"],
                        "intent": ["type": "STRING", "description": "Short human-readable description shown on the companion pill"]
                    ],
                    "required": ["action", "intent"]
                ]
            ],
            [
                "name": "run_computer_use_task",
                "description": "Hand off a multi-step desktop workflow to the Gemini Computer Use agent loop.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "goal": ["type": "STRING", "description": "Clear end-to-end objective to perform on the Mac"]
                    ],
                    "required": ["goal"]
                ]
            ]
        ]
    }

    // MARK: - Inbound Message Parsing

    public static func parseServerMessage(data: Data) -> [GeminiLiveEvent] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var events: [GeminiLiveEvent] = []

        if root["setupComplete"] != nil {
            events.append(.setupComplete)
        }

        if let serverContent = root["serverContent"] as? [String: Any] {
            if let interrupted = serverContent["interrupted"] as? Bool, interrupted {
                events.append(.interrupted)
            }

            if let inputTranscription = serverContent["inputTranscription"] as? [String: Any],
               let text = inputTranscription["text"] as? String, !text.isEmpty {
                events.append(.inputTranscript(text))
            }

            if let outputTranscription = serverContent["outputTranscription"] as? [String: Any],
               let text = outputTranscription["text"] as? String, !text.isEmpty {
                events.append(.outputTranscript(text))
            }

            if let modelTurn = serverContent["modelTurn"] as? [String: Any],
               let parts = modelTurn["parts"] as? [[String: Any]] {
                for part in parts {
                    if let text = part["text"] as? String, !text.isEmpty {
                        events.append(.textDelta(text))
                    }
                    if let inlineData = part["inlineData"] as? [String: Any],
                       let mime = inlineData["mimeType"] as? String,
                       mime.hasPrefix("audio/pcm"),
                       let base64 = inlineData["data"] as? String,
                       let pcm = Data(base64Encoded: base64) {
                        events.append(.audioChunk(pcm))
                    }
                }
            }

            if let turnComplete = serverContent["turnComplete"] as? Bool, turnComplete {
                events.append(.turnComplete)
            }
        }

        if let toolCall = root["toolCall"] as? [String: Any],
           let functionCalls = toolCall["functionCalls"] as? [[String: Any]] {
            let parsed: [GeminiLiveToolCall] = functionCalls.compactMap { call in
                guard let id = call["id"] as? String,
                      let name = call["name"] as? String else {
                    return nil
                }
                let rawArgs = (call["args"] as? [String: Any]) ?? [:]
                let mappedArgs = rawArgs.mapValues(JSONValue.fromFoundation)
                return GeminiLiveToolCall(id: id, name: name, args: mappedArgs)
            }
            if !parsed.isEmpty {
                events.append(.toolCalls(parsed))
            }
        }

        return events
    }

    // MARK: - Private Helpers

    private func startReceiveLoop(for task: URLSessionWebSocketTask) {
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    let payloadData: Data
                    switch message {
                    case .string(let text):
                        payloadData = Data(text.utf8)
                    case .data(let data):
                        payloadData = data
                    @unknown default:
                        continue
                    }

                    let events = Self.parseServerMessage(data: payloadData)
                    for event in events {
                        if case .setupComplete = event {
                            liveLogger.info("Gemini Live setupComplete received")
                            self?.isSetupComplete = true
                            self?.finishSetup(with: .success(()))
                        }
                        self?.onEvent?(event)
                    }
                } catch {
                    if !Task.isCancelled {
                        let closeCode = task.closeCode.rawValue
                        let reasonText = task.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                        liveLogger.error("Gemini Live WebSocket closed (code=\(closeCode)): \(reasonText, privacy: .public) | \(error.localizedDescription, privacy: .public)")

                        let liveErr: Error = (closeCode != 0 || !reasonText.isEmpty)
                            ? GeminiLiveError.serverClosed(code: closeCode, reason: reasonText)
                            : error
                        self?.finishSetup(with: .failure(liveErr))

                        let readableReason = !reasonText.isEmpty
                            ? "(\(closeCode)) \(reasonText)"
                            : (closeCode != 0 ? "Closed with code \(closeCode)" : error.localizedDescription)
                        self?.onEvent?(.disconnected(readableReason))
                    }
                    break
                }
            }
        }
    }

    private func sendJSONDictionary(_ dict: [String: Any], on specificTask: URLSessionWebSocketTask? = nil) async throws {
        guard let task = specificTask ?? webSocketTask else { return }
        let data = try JSONSerialization.data(withJSONObject: dict)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }
}
