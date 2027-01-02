import Foundation
import os

private let agentLogger = Logger(subsystem: "com.kiteapp.mac", category: "GeminiAgent")

public enum GeminiAgentError: LocalizedError {
    case httpError(Int, String)
    case malformedResponse(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .httpError(let code, let body):
            return "Gemini API error (\(code)): \(body.prefix(240))"
        case .malformedResponse(let detail):
            return "Unexpected Gemini response: \(detail)"
        case .cancelled:
            return "Task stopped."
        }
    }
}

public struct GeminiUsageMetadata: Equatable, Sendable {
    public let promptTokens: Int
    public let outputTokens: Int
    public let totalTokens: Int

    public init(promptTokens: Int, outputTokens: Int, totalTokens: Int) {
        self.promptTokens = promptTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
    }
}

public struct GeminiTurnOutput: Sendable {
    public let text: String
    public let actions: [DesktopAction]
    public let rawFunctionCallNames: [String]
    public let usage: GeminiUsageMetadata?

    public init(
        text: String,
        actions: [DesktopAction],
        rawFunctionCallNames: [String],
        usage: GeminiUsageMetadata? = nil
    ) {
        self.text = text
        self.actions = actions
        self.rawFunctionCallNames = rawFunctionCallNames
        self.usage = usage
    }
}

/// Strictly-Google Gemini multimodal agent supporting both:
/// 1) Guide & Annotate mode (screen context + on-screen callouts/arrows)
/// 2) Autonomous Computer Use & macOS integration loop
public final class GeminiComputerUseAgent: @unchecked Sendable {
    private let authManager: GoogleAuthManager
    private let urlSession: URLSession

    public init(authManager: GoogleAuthManager) {
        self.authManager = authManager
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 35
        config.timeoutIntervalForResource = 45
        self.urlSession = URLSession(configuration: config)
    }

    // MARK: - Single Turn Request (Used by both Guide Mode and Computer Use Loop)

    public func requestNextActions(
        goal: String,
        mode: KiteMode,
        snapshot: ScreenContextSnapshot,
        history: [String],
        settings: AppSettings,
        memoryContext: String = "",
        attachments: [NotchAttachment] = []
    ) async throws -> GeminiTurnOutput {
        let credentials = try await authManager.credentials(for: settings)
        let url = try authManager.generateContentURL(model: settings.actionModel, credentials: credentials)
        agentLogger.info("Sending \(mode.rawValue, privacy: .public) request to \(settings.actionModel, privacy: .public) (image \(snapshot.jpegData.count) bytes)")

        let body = Self.buildGenerateContentBody(
            goal: goal,
            mode: mode,
            snapshot: snapshot,
            history: history,
            apiMode: settings.computerUseAPIMode,
            memoryContext: memoryContext,
            attachments: attachments
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (k, v) in credentials.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await urlSession.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let errBody = String(data: data, encoding: .utf8) ?? ""
            agentLogger.error("Gemini API HTTP \(http.statusCode): \(errBody.prefix(240), privacy: .public)")
            throw GeminiAgentError.httpError(http.statusCode, errBody)
        }

        let parsed = try Self.parseGenerateContentResponse(data, uiElements: snapshot.uiElements)
        agentLogger.info("Gemini response: \(parsed.actions.count) actions, \(parsed.text.count) chars text")
        return parsed
    }

    /// Streams tokens live via `streamGenerateContent?alt=sse`, invoking `onTextDelta` on every chunk
    /// so the cursor speech bubble reveals words in real time, while still accumulating all tool calls cleanly.
    public func streamNextActions(
        goal: String,
        mode: KiteMode,
        snapshot: ScreenContextSnapshot,
        history: [String],
        settings: AppSettings,
        memoryContext: String = "",
        attachments: [NotchAttachment] = [],
        onTextUpdate: @escaping @Sendable (String) -> Void
    ) async throws -> GeminiTurnOutput {
        let credentials = try await authManager.credentials(for: settings)
        let url = try authManager.streamGenerateContentURL(model: settings.actionModel, credentials: credentials)
        agentLogger.info("Streaming \(mode.rawValue, privacy: .public) request to \(settings.actionModel, privacy: .public)")

        let body = Self.buildGenerateContentBody(
            goal: goal,
            mode: mode,
            snapshot: snapshot,
            history: history,
            apiMode: settings.computerUseAPIMode,
            memoryContext: memoryContext,
            attachments: attachments
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (k, v) in credentials.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await urlSession.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var errData = Data()
            for try await b in bytes {
                errData.append(b)
                if errData.count >= 2048 { break }
            }
            let errBody = String(data: errData, encoding: .utf8) ?? ""
            agentLogger.error("Gemini Stream HTTP \(http.statusCode): \(errBody.prefix(240), privacy: .public)")
            throw GeminiAgentError.httpError(http.statusCode, errBody)
        }

        var accumulatedText = ""
        var accumulatedActions: [DesktopAction] = []
        var accumulatedCallNames: [String] = []
        var latestUsage: GeminiUsageMetadata?

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let chunk = Self.parseSSEDataLine(line, uiElements: snapshot.uiElements) else { continue }

            if !chunk.text.isEmpty {
                accumulatedText += chunk.text
                onTextUpdate(accumulatedText)
            }
            if !chunk.actions.isEmpty {
                accumulatedActions.append(contentsOf: chunk.actions)
            }
            if !chunk.rawFunctionCallNames.isEmpty {
                accumulatedCallNames.append(contentsOf: chunk.rawFunctionCallNames)
            }
            if let usage = chunk.usage {
                latestUsage = usage
            }
        }

        let finalText = accumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let callSummary = accumulatedCallNames.joined(separator: ",")
        agentLogger.info("Gemini stream complete: \(accumulatedActions.count) actions [\(callSummary, privacy: .public)], \(finalText.count) chars text")
        return GeminiTurnOutput(
            text: finalText,
            actions: accumulatedActions,
            rawFunctionCallNames: accumulatedCallNames,
            usage: latestUsage
        )
    }

    /// Streams a guaranteed plain-text explanation (no function tools) — used as a fast fallback
    /// if a model returned only an `annotate_box` call without accompanying prose text.
    public func streamTextAnswerFallback(
        goal: String,
        highlightedLabel: String?,
        snapshot: ScreenContextSnapshot,
        settings: AppSettings,
        memoryContext: String = "",
        attachments: [NotchAttachment] = [],
        onTextUpdate: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let credentials = try await authManager.credentials(for: settings)
        let url = try authManager.streamGenerateContentURL(model: settings.actionModel, credentials: credentials)
        agentLogger.info("Streaming plain-text fallback answer from \(settings.actionModel, privacy: .public)")

        let highlightNote = (highlightedLabel?.isEmpty == false)
            ? "You highlighted \"\(highlightedLabel!)\" on the screen. "
            : ""
        let memSection = memoryContext.trimmingCharacters(in: .whitespacesAndNewlines)
        let userText = """
        \(highlightNote)Answer the user's question clearly and concisely in 2–4 natural sentences based on the screenshot and desktop context.
        User Question: \(goal)
        \(memSection.isEmpty ? "" : "\n\(memSection)\n")
        \(snapshot.metadataPromptBlock)
        """

        var userParts: [[String: Any]] = [
            ["text": userText],
            [
                "inlineData": [
                    "mimeType": "image/jpeg",
                    "data": snapshot.jpegData.base64EncodedString()
                ]
            ]
        ]
        userParts.append(contentsOf: Self.attachmentContentParts(for: attachments))

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": "You are Kite, a crisp, helpful macOS visual companion. Answer directly in 2–4 natural sentences without calling tools."]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": userParts
                ]
            ],
            "generationConfig": [
                "temperature": 0.25,
                "maxOutputTokens": 2048
            ] as [String: Any]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (k, v) in credentials.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await urlSession.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var errData = Data()
            for try await b in bytes {
                errData.append(b)
                if errData.count >= 2048 { break }
            }
            let errBody = String(data: errData, encoding: .utf8) ?? ""
            throw GeminiAgentError.httpError(http.statusCode, errBody)
        }

        var accumulated = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let chunk = Self.parseSSEDataLine(line) else { continue }
            if !chunk.text.isEmpty {
                accumulated += chunk.text
                onTextUpdate(accumulated)
            }
        }
        return accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Parses a single `data: {...}` SSE line from `:streamGenerateContent?alt=sse`.
    public static func parseSSEDataLine(
        _ line: String,
        uiElements: [AccessibleUIElement] = []
    ) -> GeminiTurnOutput? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let jsonStr = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !jsonStr.isEmpty, jsonStr != "[DONE]",
              let data = jsonStr.data(using: .utf8) else {
            return nil
        }
        // Reuse exact response parser without trimming intermediate whitespace inside streaming deltas
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let usage = parseUsageMetadata(from: root)
        var textDelta = ""
        var actions: [DesktopAction] = []
        var callNames: [String] = []

        if let candidates = root["candidates"] as? [[String: Any]],
           let first = candidates.first,
           let content = first["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            for part in parts {
                // Skip internal model thought/reasoning parts on Gemini 2.5 thinking models
                if (part["thought"] as? Bool) == true { continue }
                if let text = part["text"] as? String {
                    textDelta += text
                }
                if let fn = part["functionCall"] as? [String: Any],
                   let name = fn["name"] as? String {
                    callNames.append(name)
                    let rawArgs = (fn["args"] as? [String: Any]) ?? [:]
                    let args = rawArgs.mapValues(JSONValue.fromFoundation)
                    if let action = parseFunctionCall(name: name, args: args, uiElements: uiElements) {
                        actions.append(action)
                    }
                }
            }
        } else if usage == nil {
            return nil
        }

        return GeminiTurnOutput(text: textDelta, actions: actions, rawFunctionCallNames: callNames, usage: usage)
    }

    public static func parseUsageMetadata(from root: [String: Any]) -> GeminiUsageMetadata? {
        guard let meta = root["usageMetadata"] as? [String: Any] else { return nil }
        let prompt = (meta["promptTokenCount"] as? Int) ?? 0
        let output = (meta["candidatesTokenCount"] as? Int) ?? 0
        let total = (meta["totalTokenCount"] as? Int) ?? (prompt + output)
        guard prompt > 0 || output > 0 || total > 0 else { return nil }
        return GeminiUsageMetadata(promptTokens: prompt, outputTokens: output, totalTokens: total)
    }

    // MARK: - Request Builder

    public static func attachmentContentParts(for attachments: [NotchAttachment]) -> [[String: Any]] {
        var extra: [[String: Any]] = []
        for attachment in attachments {
            if let data = attachment.inlineData {
                extra.append(["text": "[Attached \(attachment.kind.rawValue): \(attachment.name)]"])
                extra.append([
                    "inlineData": [
                        "mimeType": attachment.mimeType,
                        "data": data.base64EncodedString()
                    ]
                ])
            } else if let text = attachment.textContent, !text.isEmpty {
                extra.append(["text": "[Attached File: \(attachment.name)]\n\(text)"])
            }
        }
        return extra
    }

    public static func buildGenerateContentBody(
        goal: String,
        mode: KiteMode,
        snapshot: ScreenContextSnapshot,
        history: [String],
        apiMode: ComputerUseAPIMode,
        memoryContext: String = "",
        attachments: [NotchAttachment] = []
    ) -> [String: Any] {
        let historyBlock = history.isEmpty
            ? "No actions executed yet."
            : history.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")

        let systemText: String
        switch mode {
        case .auto:
            systemText = """
            You are Kite, a sharp, proactive, genuinely helpful macOS desktop companion & action assistant.
            Look closely at the actual content on the screenshot, `Active Browser URL`, `Element Directly Under Cursor`, `Interactive UI Elements`, `User Selected Screen Region`, and `Selected Text`.
            Never give vague, surface-level captions like "You have a browser open." Always be specific, informative, and useful like a real expert sitting beside the user!
            Decide intelligently how to help:
            1. **GUIDED HOVER TOUR (`guided_tour`) — BEST for screen overviews, explaining pages/UIs, reviewing work, or pointing out multiple key spots**:
               - When the user asks "what do you see on my screen?", "explain this page", "what's going on here?", "review this", or "help me navigate this":
               - Call `guided_tour` with **2 to 4 concrete, helpful stops** pointing to the most important parts of the screen.
               - For EVERY stop, prefer `element_id` from `[Interactive UI Elements]` if listed, OR provide a tight, exact `box_2d: [ymin, xmin, ymax, xmax]` (0..1000, `[top, left, bottom, right]` tightly hugging the exact UI region/panel/button on the screenshot!).
               - Kite will smoothly glide its Star over each part of the screen one by one, highlighting just that spot while showing each stop's crisp, informative 1–2 sentence `callout` in the compact cursor bubble, and displaying all stops + your overall `summary` in the Notch Chat so the user can ask follow-up questions or click any slide again.
            2. **DO IT (Action requests)** — If the user asks you to open an app, open a website, create a Note/Reminder/Calendar event, draft an email, reveal a file in Finder, run an Apple Shortcut, write/rewrite/insert text into their active app, copy text, click a button, scroll, or complete a workflow:
               - Prefer instant native macOS tools whenever applicable: `open_app`, `open_url`, `create_note`, `create_reminder`, `create_calendar_event`, `draft_email`, `draft_message`, `control_media`, `browser_tabs`, `reveal_in_finder`, `run_shortcut`, `insert_text`, `copy_to_clipboard`.
               - If the user asks you to remember/forget a preference or fact ("remember that…", "forget my…"), call `save_memory` or `forget_memory`. If they ask to save a reusable workflow/automation, call `save_workflow`.
               - When clicking a visible button, tab, link, checkbox, or field listed in `[Interactive UI Elements in Active Window]`, prefer `click_element(element_id)` for exact pixel accuracy (or `click_at(x, y)` if not listed).
               - Prefer 1–2 high-confidence actions per turn so you can see the updated screen, then call `finish_task` with a brief summary when done.
            3. **SINGLE-SPOT EXPLAIN** — If the user asks about ONE specific button, error, or selected text right under their pointer:
               - Reply directly with a sharp, informative 2–3 sentence explanation (and optionally one `annotate_box` around that single spot so Kite hovers right beside it). Never call `annotate_box` alone without also writing your full explanation!
            4. **INTERACTIVE STEP-BY-STEP WALKTHROUGH ("walk me through…", "show me step by step…")** — Call `show_walkthrough` with 2–6 ordered steps so the user can step through manually with Next/Prev.
            Never clutter the screen with multiple simultaneous boxes. Never guess passwords or bypass security dialogs.
            """
        case .guide:
            systemText = """
            You are Kite, a sharp, observant, genuinely helpful macOS visual assistant.
            Read the real content on screen—text, code, errors, UI controls, `Active Browser URL`, `User Cursor Position`, `User Selected Screen Region`, and `Selected Text`—and give genuinely useful, specific help.
            VISUAL GUIDANCE RULES:
            - For broad screen/page questions ("what do you see?", "explain this screen", "spot issues", "what should I notice here?"), call `guided_tour` with **2 to 4 stops** so the Kite Star glides smoothly to each relevant part of the screen one by one and explains it right where it hovers.
            - For a single focused element right at `User Cursor Position` or inside `User Selected Screen Region`, call `annotate_box` AT MOST ONCE to tightly frame that ONE area AND write a crisp, genuinely helpful 2–3 sentence explanation.
            - If the user explicitly asks to step through manually ("walk me through…", "show me step by step"), call `show_walkthrough`.
            - NEVER draw multiple boxes on screen at the same time. Do NOT click or type.
            """
        case .computerUse, .liveVoice:
            systemText = """
            You are Gemini, a fast, precise macOS Computer Use agent.
            Look at the current screenshot and Desktop Context, then choose the next desktop action(s) to accomplish the user's goal.
            Coordinate system: normalized 0..1000 with (0,0) at top-left and (1000,1000) at bottom-right.
            Rules:
            - Prefer fast native tools (`open_app`, `open_url`, `insert_text`, `copy_to_clipboard`) whenever they accomplish a step directly.
            - Always include a concise `intent` describing what you are doing.
            - Prefer 1–2 high-confidence actions per turn so you can re-check the updated screen.
            - When the goal is complete, call `finish_task` with a short summary.
            - Never guess passwords or bypass security dialogs; ask the user via `finish_task` if credentials are needed.
            """
        }

        let memorySection = memoryContext.trimmingCharacters(in: .whitespacesAndNewlines)
        let userText: String
        if memorySection.isEmpty {
            userText = """
            User Goal: \(goal)

            \(snapshot.metadataPromptBlock)

            Recent Action History:
            \(historyBlock)
            """
        } else {
            userText = """
            User Goal: \(goal)

            \(memorySection)

            \(snapshot.metadataPromptBlock)

            Recent Action History:
            \(historyBlock)
            """
        }

        let tools: [[String: Any]]
        if mode == .computerUse && apiMode == .nativeComputerUse {
            tools = [
                [
                    "computerUse": [
                        "environment": "ENVIRONMENT_BROWSER"
                    ]
                ],
                [
                    "functionDeclarations": annotationAndFinishDeclarations() + memoryAndWorkflowDeclarations()
                ]
            ]
        } else {
            let declarations = mode == .guide
                ? singleFocusGuideDeclarations() + memoryAndWorkflowDeclarations()
                : nativeMacActionDeclarations() + memoryAndWorkflowDeclarations() + desktopActionDeclarations() + singleFocusGuideDeclarations()
            tools = [
                ["functionDeclarations": declarations]
            ]
        }

        var userParts: [[String: Any]] = [
            ["text": userText],
            [
                "inlineData": [
                    "mimeType": "image/jpeg",
                    "data": snapshot.jpegData.base64EncodedString()
                ]
            ]
        ]
        userParts.append(contentsOf: Self.attachmentContentParts(for: attachments))

        return [
            "systemInstruction": [
                "parts": [["text": systemText]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": userParts
                ]
            ],
            "tools": tools,
            "generationConfig": [
                "temperature": 0.2,
                "maxOutputTokens": 2048
            ] as [String: Any]
        ]
    }

    // MARK: - Response Parser (Supports both Structured Tools and Native Computer Use calls)

    public static func parseGenerateContentResponse(
        _ data: Data,
        uiElements: [AccessibleUIElement] = []
    ) throws -> GeminiTurnOutput {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            let raw = String(data: data, encoding: .utf8) ?? "<binary>"
            throw GeminiAgentError.malformedResponse(String(raw.prefix(200)))
        }

        var textPieces: [String] = []
        var actions: [DesktopAction] = []
        var callNames: [String] = []

        for part in parts {
            if (part["thought"] as? Bool) == true { continue }
            if let text = part["text"] as? String, !text.isEmpty {
                textPieces.append(text)
            }
            if let fn = part["functionCall"] as? [String: Any],
               let name = fn["name"] as? String {
                callNames.append(name)
                let rawArgs = (fn["args"] as? [String: Any]) ?? [:]
                let args = rawArgs.mapValues(JSONValue.fromFoundation)
                if let action = parseFunctionCall(name: name, args: args, uiElements: uiElements) {
                    actions.append(action)
                }
            }
        }

        let usage = parseUsageMetadata(from: root)
        return GeminiTurnOutput(
            text: textPieces.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            actions: actions,
            rawFunctionCallNames: callNames,
            usage: usage
        )
    }

    /// Maps structured desktop tool names, Accessibility `click_element`, OR native Gemini `computer_use` action names into `DesktopAction`.
    public static func parseFunctionCall(
        name: String,
        args: [String: JSONValue],
        uiElements: [AccessibleUIElement] = []
    ) -> DesktopAction? {
        let intent = args["intent"]?.stringValue ?? args["label"]?.stringValue ?? friendlyIntent(for: name)

        switch name {
        case "click_element":
            guard let elementID = args["element_id"]?.intValue,
                  let match = uiElements.first(where: { $0.id == elementID }) else {
                return nil
            }
            let clickType = args["click_type"]?.stringValue?.lowercased() ?? "single"
            let fallbackIntent = match.title.isEmpty ? "Clicking element #\(elementID)" : "Clicking \(match.title)"
            let resolvedIntent = args["intent"]?.stringValue ?? fallbackIntent
            switch clickType {
            case "double":
                return DesktopAction(kind: .doubleClick(point: match.center), intent: resolvedIntent)
            case "right":
                return DesktopAction(kind: .rightClick(point: match.center), intent: resolvedIntent)
            default:
                return DesktopAction(kind: .click(point: match.center), intent: resolvedIntent)
            }

        case "click", "click_at":
            guard let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue else { return nil }
            return DesktopAction(kind: .click(point: NormalizedPoint(x: x, y: y)), intent: intent)

        case "double_click", "double_click_at":
            guard let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue else { return nil }
            return DesktopAction(kind: .doubleClick(point: NormalizedPoint(x: x, y: y)), intent: intent)

        case "right_click", "right_click_at":
            guard let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue else { return nil }
            return DesktopAction(kind: .rightClick(point: NormalizedPoint(x: x, y: y)), intent: intent)

        case "hover_at", "move_cursor":
            guard let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue else { return nil }
            return DesktopAction(kind: .move(point: NormalizedPoint(x: x, y: y)), intent: intent)

        case "drag_and_drop":
            guard let fx = (args["from_x"] ?? args["x"])?.doubleValue,
                  let fy = (args["from_y"] ?? args["y"])?.doubleValue,
                  let tx = (args["to_x"] ?? args["destination_x"])?.doubleValue,
                  let ty = (args["to_y"] ?? args["destination_y"])?.doubleValue else { return nil }
            return DesktopAction(
                kind: .drag(from: NormalizedPoint(x: fx, y: fy), to: NormalizedPoint(x: tx, y: ty)),
                intent: intent
            )

        case "type_text", "type_text_at":
            guard let text = args["text"]?.stringValue else { return nil }
            let pressEnter = args["press_enter"]?.boolValue ?? false
            return DesktopAction(kind: .typeText(text: text, pressEnter: pressEnter), intent: intent)

        case "press_key", "key_combination":
            if let keys = args["keys"]?.arrayValue?.compactMap(\.stringValue), !keys.isEmpty {
                return DesktopAction(kind: .pressKey(keys: keys), intent: intent)
            }
            if let combo = args["keys"]?.stringValue {
                let parts = combo.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
                if !parts.isEmpty {
                    return DesktopAction(kind: .pressKey(keys: parts), intent: intent)
                }
            }
            return nil

        case "scroll", "scroll_at", "scroll_document":
            let x = args["x"]?.doubleValue ?? 500
            let y = args["y"]?.doubleValue ?? 500
            let dx = args["delta_x"]?.intValue ?? 0
            var dy = args["delta_y"]?.intValue ?? 0
            if dy == 0, let direction = args["direction"]?.stringValue?.lowercased() {
                let magnitude = args["magnitude"]?.intValue ?? 5
                switch direction {
                case "down": dy = -magnitude
                case "up": dy = magnitude
                default: break
                }
            }
            return DesktopAction(kind: .scroll(point: NormalizedPoint(x: x, y: y), deltaX: dx, deltaY: dy), intent: intent)

        case "open_app":
            guard let name = args["name"]?.stringValue, !name.isEmpty else { return nil }
            return DesktopAction(kind: .openApp(name: name), intent: args["intent"]?.stringValue ?? "Opening \(name)…")

        case "open_url":
            guard let url = args["url"]?.stringValue, !url.isEmpty else { return nil }
            return DesktopAction(kind: .openURL(url: url), intent: args["intent"]?.stringValue ?? "Opening link…")

        case "insert_text":
            guard let text = args["text"]?.stringValue else { return nil }
            return DesktopAction(kind: .insertText(text: text), intent: args["intent"]?.stringValue ?? "Inserting text…")

        case "copy_to_clipboard":
            guard let text = args["text"]?.stringValue else { return nil }
            return DesktopAction(kind: .copyToClipboard(text: text), intent: args["intent"]?.stringValue ?? "Copied to clipboard")

        case "create_note":
            guard let title = args["title"]?.stringValue, !title.isEmpty else { return nil }
            let body = args["body"]?.stringValue ?? ""
            let folder = args["folder"]?.stringValue
            return DesktopAction(kind: .createNote(title: title, body: body, folder: folder), intent: args["intent"]?.stringValue ?? "Creating note \(title)…")

        case "create_reminder":
            guard let title = args["title"]?.stringValue, !title.isEmpty else { return nil }
            let notes = args["notes"]?.stringValue
            let listName = args["list_name"]?.stringValue
            return DesktopAction(kind: .createReminder(title: title, notes: notes, listName: listName), intent: args["intent"]?.stringValue ?? "Adding reminder…")

        case "create_calendar_event":
            guard let title = args["title"]?.stringValue, !title.isEmpty,
                  let startISO = args["start_iso"]?.stringValue, !startISO.isEmpty else { return nil }
            let endISO = args["end_iso"]?.stringValue
            let notes = args["notes"]?.stringValue
            return DesktopAction(kind: .createCalendarEvent(title: title, startISO: startISO, endISO: endISO, notes: notes), intent: args["intent"]?.stringValue ?? "Scheduling \(title)…")

        case "draft_email":
            let to = args["to"]?.stringValue ?? ""
            let subject = args["subject"]?.stringValue ?? ""
            let body = args["body"]?.stringValue ?? ""
            return DesktopAction(kind: .draftEmail(to: to, subject: subject, body: body), intent: args["intent"]?.stringValue ?? "Drafting email…")

        case "reveal_in_finder":
            guard let path = args["path"]?.stringValue, !path.isEmpty else { return nil }
            return DesktopAction(kind: .revealInFinder(path: path), intent: args["intent"]?.stringValue ?? "Opening in Finder…")

        case "run_shortcut":
            guard let name = args["name"]?.stringValue, !name.isEmpty else { return nil }
            let input = args["input"]?.stringValue
            return DesktopAction(kind: .runShortcut(name: name, input: input), intent: args["intent"]?.stringValue ?? "Running shortcut \(name)…")

        case "control_media":
            guard let command = args["command"]?.stringValue, !command.isEmpty else { return nil }
            let app = args["app"]?.stringValue
            return DesktopAction(kind: .controlMedia(command: command, app: app), intent: args["intent"]?.stringValue ?? "Controlling media (\(command))…")

        case "draft_message":
            let recipient = args["recipient"]?.stringValue ?? ""
            let body = args["body"]?.stringValue ?? ""
            return DesktopAction(kind: .draftMessage(recipient: recipient, body: body), intent: args["intent"]?.stringValue ?? "Drafting message…")

        case "browser_tabs":
            let action = args["action"]?.stringValue ?? "list"
            let url = args["url"]?.stringValue
            return DesktopAction(kind: .browserTabs(action: action, url: url), intent: args["intent"]?.stringValue ?? "Managing browser tabs…")

        case "save_memory":
            guard let content = args["content"]?.stringValue, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let category = args["category"]?.stringValue ?? "preference"
            return DesktopAction(kind: .saveMemory(content: content, category: category), intent: args["intent"]?.stringValue ?? "Remembering preference…")

        case "forget_memory":
            guard let query = args["query"]?.stringValue, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return DesktopAction(kind: .forgetMemory(query: query), intent: args["intent"]?.stringValue ?? "Forgetting memory…")

        case "save_workflow":
            guard let name = args["name"]?.stringValue, !name.isEmpty,
                  let trigger = args["trigger"]?.stringValue, !trigger.isEmpty,
                  let instructions = args["instructions"]?.stringValue, !instructions.isEmpty else { return nil }
            let rawMode = args["mode"]?.stringValue?.lowercased() ?? "auto"
            let resolvedMode: KiteMode = {
                switch rawMode {
                case "guide", "ask": return .guide
                case "automate", "computer_use", "computeruse": return .computerUse
                default: return .auto
                }
            }()
            return DesktopAction(
                kind: .saveWorkflow(name: name, trigger: trigger, instructions: instructions, mode: resolvedMode),
                intent: args["intent"]?.stringValue ?? "Saving workflow '\(name)'…"
            )

        case "show_walkthrough":
            guard let rawSteps = args["steps"]?.arrayValue, !rawSteps.isEmpty else { return nil }
            var steps: [WalkthroughStep] = []
            for (idx, item) in rawSteps.enumerated() {
                guard case .object(let obj) = item else { continue }
                let title = obj["title"]?.stringValue ?? "Step \(idx + 1)"
                let detail = obj["detail"]?.stringValue ?? title

                var rect: NormalizedRect?
                if let elID = obj["element_id"]?.intValue,
                   let match = uiElements.first(where: { $0.id == elID }) {
                    rect = match.rect
                } else if let boxArr = obj["box_2d"]?.arrayValue?.compactMap(\.doubleValue),
                          let parsedBox = NormalizedRect(box2D: boxArr) {
                    rect = parsedBox
                } else if let x = obj["x"]?.doubleValue,
                          let y = obj["y"]?.doubleValue,
                          let w = obj["width"]?.doubleValue,
                          let h = obj["height"]?.doubleValue {
                    rect = NormalizedRect(x: x, y: y, width: w, height: h)
                }

                let arrowTo: NormalizedPoint? = {
                    if let tx = obj["to_x"]?.doubleValue, let ty = obj["to_y"]?.doubleValue {
                        return NormalizedPoint(x: tx, y: ty)
                    }
                    return rect?.center
                }()

                let arrowFrom: NormalizedPoint? = {
                    if let fx = obj["from_x"]?.doubleValue, let fy = obj["from_y"]?.doubleValue {
                        return NormalizedPoint(x: fx, y: fy)
                    }
                    guard let to = arrowTo else { return nil }
                    let offsetX: Double = to.x > 500 ? -110 : 110
                    let offsetY: Double = to.y > 500 ? -85 : 85
                    return NormalizedPoint(x: to.x + offsetX, y: to.y + offsetY)
                }()

                steps.append(
                    WalkthroughStep(
                        stepNumber: idx + 1,
                        title: title,
                        detail: detail,
                        rect: rect,
                        arrowFrom: arrowFrom,
                        arrowTo: arrowTo
                    )
                )
            }
            guard !steps.isEmpty else { return nil }
            let summary = args["summary"]?.stringValue ?? "Walkthrough ready (\(steps.count) steps)"
            return DesktopAction(kind: .showWalkthrough(steps: steps, summary: summary), intent: summary)

        case "guided_tour":
            guard let rawStops = args["stops"]?.arrayValue, !rawStops.isEmpty else { return nil }
            var stops: [GuidedTourStop] = []
            for (idx, item) in rawStops.enumerated() {
                guard case .object(let obj) = item else { continue }
                let callout = (obj["callout"]?.stringValue ?? obj["detail"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !callout.isEmpty else { continue }
                let title = obj["title"]?.stringValue ?? "Spot \(idx + 1)"

                var rect: NormalizedRect?
                var point: NormalizedPoint?

                if let elID = obj["element_id"]?.intValue,
                   let match = uiElements.first(where: { $0.id == elID }) {
                    rect = match.rect
                    point = match.center
                }
                if rect == nil,
                   let boxArr = obj["box_2d"]?.arrayValue?.compactMap(\.doubleValue),
                   let parsedBox = NormalizedRect(box2D: boxArr),
                   parsedBox.width > 0, parsedBox.height > 0 {
                    rect = parsedBox
                    point = parsedBox.center
                }
                if rect == nil,
                   let x = obj["x"]?.doubleValue,
                   let y = obj["y"]?.doubleValue,
                   let w = obj["width"]?.doubleValue,
                   let h = obj["height"]?.doubleValue,
                   w > 0, h > 0 {
                    let r = NormalizedRect(x: x, y: y, width: w, height: h)
                    rect = r
                    point = r.center
                }
                if point == nil,
                   let px = obj["x"]?.doubleValue,
                   let py = obj["y"]?.doubleValue {
                    point = NormalizedPoint(x: px, y: py)
                }

                let resolvedPoint = point ?? NormalizedPoint(x: 500, y: 500)
                stops.append(GuidedTourStop(title: title, callout: callout, point: resolvedPoint, rect: rect))
            }
            guard !stops.isEmpty else { return nil }
            let summary = (args["summary"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedSummary = summary.isEmpty
                ? stops.map { "\($0.title): \($0.callout)" }.joined(separator: "\n")
                : summary
            return DesktopAction(kind: .guidedTour(stops: stops, summary: resolvedSummary), intent: "Guiding across \(stops.count) spots")

        case "wait", "wait_5_seconds":
            let seconds = args["seconds"]?.doubleValue ?? 1.5
            return DesktopAction(kind: .wait(seconds: min(max(seconds, 0.2), 10)), intent: intent)

        case "annotate_box", "highlight_region":
            let rect: NormalizedRect?
            if let elID = args["element_id"]?.intValue,
               let match = uiElements.first(where: { $0.id == elID }) {
                rect = match.rect
            } else if let boxArr = args["box_2d"]?.arrayValue?.compactMap(\.doubleValue),
                      let parsedBox = NormalizedRect(box2D: boxArr) {
                rect = parsedBox
            } else if let x = args["x"]?.doubleValue,
                      let y = args["y"]?.doubleValue,
                      let width = args["width"]?.doubleValue,
                      let height = args["height"]?.doubleValue {
                rect = NormalizedRect(x: x, y: y, width: width, height: height)
            } else {
                rect = nil
            }
            guard let rect else { return nil }
            return DesktopAction(kind: .annotateBox(rect: rect, label: args["label"]?.stringValue), intent: intent)

        case "annotate_arrow", "point_arrow":
            guard let fx = args["from_x"]?.doubleValue,
                  let fy = args["from_y"]?.doubleValue,
                  let tx = args["to_x"]?.doubleValue,
                  let ty = args["to_y"]?.doubleValue else { return nil }
            return DesktopAction(
                kind: .annotateArrow(
                    from: NormalizedPoint(x: fx, y: fy),
                    to: NormalizedPoint(x: tx, y: ty),
                    label: args["label"]?.stringValue
                ),
                intent: intent
            )

        case "clear_annotations":
            return DesktopAction(kind: .clearAnnotations, intent: "Clearing screen annotations")

        case "finish_task":
            let summary = args["summary"]?.stringValue ?? "Done"
            return DesktopAction(kind: .finish(summary: summary), intent: summary)

        case "perform_desktop_action":
            guard let sub = args["action"]?.stringValue else { return nil }
            return parseFunctionCall(name: sub, args: args)

        default:
            return nil
        }
    }

    private static func friendlyIntent(for name: String) -> String {
        switch name {
        case "click", "click_at": return "Clicking element…"
        case "double_click", "double_click_at": return "Double-clicking…"
        case "right_click", "right_click_at": return "Opening context menu…"
        case "type_text", "type_text_at": return "Typing text…"
        case "press_key", "key_combination": return "Pressing shortcut…"
        case "scroll", "scroll_at", "scroll_document": return "Scrolling…"
        case "annotate_box", "highlight_region": return "Highlighting on screen"
        case "annotate_arrow", "point_arrow": return "Pointing to element"
        default: return name.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    // MARK: - Tool Schemas

    private static func nativeMacActionDeclarations() -> [[String: Any]] {
        [
            [
                "name": "open_app",
                "description": "Immediately launch or switch to a macOS application by name (e.g. \"Safari\", \"Spotify\", \"Notes\", \"Calendar\", \"Mail\", \"Terminal\", \"Finder\", \"Messages\").",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "name": ["type": "STRING", "description": "macOS application name"],
                        "intent": ["type": "STRING", "description": "Short label like 'Opening Safari'"]
                    ],
                    "required": ["name", "intent"]
                ]
            ],
            [
                "name": "open_url",
                "description": "Open a website URL or Google Search URL in the user's default browser (e.g. 'https://www.google.com/search?q=...').",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "url": ["type": "STRING", "description": "Full https:// URL to open"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["url", "intent"]
                ]
            ],
            [
                "name": "insert_text",
                "description": "Insert generated or rewritten text directly into the currently focused text field in the user's active app (replaces any selected text — ideal for 'Help me write', replies, emails, code, or rewrites).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "text": ["type": "STRING", "description": "Text to insert directly into the active app"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["text", "intent"]
                ]
            ],
            [
                "name": "copy_to_clipboard",
                "description": "Copy useful text, code, or summary directly to the user's macOS clipboard.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "text": ["type": "STRING"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["text", "intent"]
                ]
            ],
            [
                "name": "create_note",
                "description": "Create a new note in Apple Notes.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "title": ["type": "STRING"],
                        "body": ["type": "STRING"],
                        "folder": ["type": "STRING", "description": "Optional Notes folder name"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["title", "body", "intent"]
                ]
            ],
            [
                "name": "create_reminder",
                "description": "Create a new item in Apple Reminders.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "title": ["type": "STRING"],
                        "notes": ["type": "STRING"],
                        "list_name": ["type": "STRING"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["title", "intent"]
                ]
            ],
            [
                "name": "create_calendar_event",
                "description": "Create an event in Apple Calendar using ISO-8601 local timestamps (e.g. '2026-12-28T15:00').",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "title": ["type": "STRING"],
                        "start_iso": ["type": "STRING"],
                        "end_iso": ["type": "STRING"],
                        "notes": ["type": "STRING"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["title", "start_iso", "intent"]
                ]
            ],
            [
                "name": "draft_email",
                "description": "Open a pre-filled Apple Mail compose draft (never sends automatically).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "to": ["type": "STRING"],
                        "subject": ["type": "STRING"],
                        "body": ["type": "STRING"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["subject", "body", "intent"]
                ]
            ],
            [
                "name": "reveal_in_finder",
                "description": "Open a folder or reveal a file in Finder (supports ~ paths like '~/Downloads').",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "path": ["type": "STRING"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["path", "intent"]
                ]
            ],
            [
                "name": "run_shortcut",
                "description": "Run a macOS Apple Shortcut by name with optional text input.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "name": ["type": "STRING"],
                        "input": ["type": "STRING"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["name", "intent"]
                ]
            ],
            [
                "name": "control_media",
                "description": "Control Spotify or Apple Music playback ('play', 'pause', 'toggle', 'next', 'previous', 'status').",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "command": ["type": "STRING", "description": "play, pause, toggle, next, previous, or status"],
                        "app": ["type": "STRING", "description": "Optional: 'Spotify' or 'Music'"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["command", "intent"]
                ]
            ],
            [
                "name": "draft_message",
                "description": "Open an Apple Messages compose draft for a recipient (never sends automatically).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "recipient": ["type": "STRING", "description": "Phone number, email, or contact identifier"],
                        "body": ["type": "STRING", "description": "Message draft text"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["body", "intent"]
                ]
            ],
            [
                "name": "browser_tabs",
                "description": "Inspect or manage browser tabs in Safari, Chrome, Arc, Brave, or Edge ('list', 'new_tab', 'close_tab').",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "action": ["type": "STRING", "description": "list, new_tab, or close_tab"],
                        "url": ["type": "STRING", "description": "Optional URL when action is 'new_tab'"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["action", "intent"]
                ]
            ]
        ]
    }

    private static func memoryAndWorkflowDeclarations() -> [[String: Any]] {
        [
            [
                "name": "save_memory",
                "description": "Save a persistent local fact or user preference privately on this Mac when the user says 'remember that…' or states a reusable preference.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "content": ["type": "STRING", "description": "Concise fact or preference to remember"],
                        "category": ["type": "STRING", "description": "Optional category: preference, fact, contact, or context"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["content", "intent"]
                ]
            ],
            [
                "name": "forget_memory",
                "description": "Delete matching saved local memories when the user asks you to forget something.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "query": ["type": "STRING", "description": "Keyword or phrase describing what to forget"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["query", "intent"]
                ]
            ],
            [
                "name": "save_workflow",
                "description": "Save a custom reusable Kite workflow triggered by a short phrase or /command.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "name": ["type": "STRING", "description": "Human-friendly workflow name"],
                        "trigger": ["type": "STRING", "description": "Short trigger phrase like 'morning' or 'standup'"],
                        "instructions": ["type": "STRING", "description": "Detailed instructions Kite should follow when this workflow is triggered"],
                        "mode": ["type": "STRING", "description": "Optional: 'auto' (default), 'guide', or 'automate'"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["name", "trigger", "instructions", "intent"]
                ]
            ]
        ]
    }

    private static func desktopActionDeclarations() -> [[String: Any]] {
        [
            [
                "name": "click_element",
                "description": "Pixel-accurately click an interactive UI element by its `#id` from `[Interactive UI Elements in Active Window]`.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "element_id": ["type": "INTEGER", "description": "The #id number of the element from the Accessibility list"],
                        "click_type": ["type": "STRING", "description": "Optional: 'single' (default), 'double', or 'right'"],
                        "intent": ["type": "STRING", "description": "Short label of what you are clicking"]
                    ],
                    "required": ["element_id", "intent"]
                ]
            ],
            [
                "name": "click_at",
                "description": "Left-click at normalized (x, y) screen coordinates in 0..1000.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "x": ["type": "NUMBER"],
                        "y": ["type": "NUMBER"],
                        "intent": ["type": "STRING", "description": "Short label of what you are clicking"]
                    ],
                    "required": ["x", "y", "intent"]
                ]
            ],
            [
                "name": "double_click_at",
                "description": "Double-click at normalized (x, y) coordinates.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "x": ["type": "NUMBER"],
                        "y": ["type": "NUMBER"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["x", "y", "intent"]
                ]
            ],
            [
                "name": "right_click_at",
                "description": "Right-click at normalized (x, y) coordinates.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "x": ["type": "NUMBER"],
                        "y": ["type": "NUMBER"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["x", "y", "intent"]
                ]
            ],
            [
                "name": "drag_and_drop",
                "description": "Drag from (from_x, from_y) to (to_x, to_y) in normalized 0..1000 coordinates.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "from_x": ["type": "NUMBER"],
                        "from_y": ["type": "NUMBER"],
                        "to_x": ["type": "NUMBER"],
                        "to_y": ["type": "NUMBER"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["from_x", "from_y", "to_x", "to_y", "intent"]
                ]
            ],
            [
                "name": "type_text",
                "description": "Type text into the currently focused field.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "text": ["type": "STRING"],
                        "press_enter": ["type": "BOOLEAN"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["text", "intent"]
                ]
            ],
            [
                "name": "press_key",
                "description": "Press a key or shortcut combo, e.g. [\"cmd\", \"k\"], [\"cmd\", \"space\"], [\"return\"], [\"escape\"].",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "keys": ["type": "ARRAY", "items": ["type": "STRING"]],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["keys", "intent"]
                ]
            ],
            [
                "name": "scroll_at",
                "description": "Scroll at normalized (x, y) coordinates. Negative delta_y scrolls down, positive scrolls up.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "x": ["type": "NUMBER"],
                        "y": ["type": "NUMBER"],
                        "delta_x": ["type": "INTEGER"],
                        "delta_y": ["type": "INTEGER"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["x", "y", "delta_y", "intent"]
                ]
            ],
            [
                "name": "wait",
                "description": "Wait briefly for UI or page load before the next screenshot.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "seconds": ["type": "NUMBER"],
                        "intent": ["type": "STRING"]
                    ],
                    "required": ["seconds", "intent"]
                ]
            ]
        ]
    }

    private static func singleFocusGuideDeclarations() -> [[String: Any]] {
        [
            [
                "name": "annotate_box",
                "description": "Draw ONE tightly fitted highlight box around a specific UI element or area. Prefer `element_id` from `[Interactive UI Elements]` when available, or supply `box_2d: [ymin, xmin, ymax, xmax]` in 0..1000 image coordinates.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "element_id": ["type": "INTEGER", "description": "Preferred: Accessibility #id from [Interactive UI Elements]"],
                        "box_2d": [
                            "type": "ARRAY",
                            "items": ["type": "NUMBER"],
                            "description": "Tight bounding box [ymin, xmin, ymax, xmax] in 0..1000 coordinates (top, left, bottom, right)"
                        ],
                        "label": ["type": "STRING", "description": "Short 2-5 word title for this focused area"]
                    ],
                    "required": ["label"]
                ]
            ],
            [
                "name": "guided_tour",
                "description": "Smoothly glide the Kite Star across 2 to 4 relevant parts of the screen one by one, hovering over each spot with a tightly fitted highlight box while showing a crisp, genuinely helpful 1–2 sentence callout in the compact cursor bubble. Use `element_id` when listed, or tight `box_2d: [ymin, xmin, ymax, xmax]` coordinates (0..1000).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "summary": ["type": "STRING", "description": "Helpful 2–3 sentence overall takeaway shown in the Notch Chat"],
                        "stops": [
                            "type": "ARRAY",
                            "items": [
                                "type": "OBJECT",
                                "properties": [
                                    "title": ["type": "STRING", "description": "Short 2–4 word spot label"],
                                    "callout": ["type": "STRING", "description": "Crisp, informative 1–2 sentence insight shown in the cursor bubble while hovering here"],
                                    "element_id": ["type": "INTEGER", "description": "Preferred: Accessibility #id from [Interactive UI Elements]"],
                                    "box_2d": [
                                        "type": "ARRAY",
                                        "items": ["type": "NUMBER"],
                                        "description": "Tight bounding box [ymin, xmin, ymax, xmax] in 0..1000 coordinates (top, left, bottom, right)"
                                    ]
                                ],
                                "required": ["title", "callout"]
                            ]
                        ]
                    ],
                    "required": ["stops", "summary"]
                ]
            ],
            [
                "name": "show_walkthrough",
                "description": "Present an interactive step-by-step visual walkthrough (shown one clean highlighted step + directional arrow at a time) when the user asks 'walk me through…' or 'show me how step by step'. Use `element_id` or tight `box_2d: [ymin, xmin, ymax, xmax]` (0..1000).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "summary": ["type": "STRING", "description": "Brief overview of the walkthrough"],
                        "steps": [
                            "type": "ARRAY",
                            "items": [
                                "type": "OBJECT",
                                "properties": [
                                    "title": ["type": "STRING", "description": "Short 2-5 word step title"],
                                    "detail": ["type": "STRING", "description": "Clear 1-2 sentence instruction for this step"],
                                    "element_id": ["type": "INTEGER", "description": "Preferred: Accessibility #id from [Interactive UI Elements]"],
                                    "box_2d": [
                                        "type": "ARRAY",
                                        "items": ["type": "NUMBER"],
                                        "description": "Tight bounding box [ymin, xmin, ymax, xmax] in 0..1000 coordinates (top, left, bottom, right)"
                                    ]
                                ],
                                "required": ["title", "detail"]
                            ]
                        ]
                    ],
                    "required": ["steps", "summary"]
                ]
            ],
            [
                "name": "clear_annotations",
                "description": "Clear any existing highlight box.",
                "parameters": ["type": "OBJECT", "properties": [:]]
            ],
            [
                "name": "finish_task",
                "description": "Provide the concise spoken/bubble explanation for the user.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "summary": ["type": "STRING"]
                    ],
                    "required": ["summary"]
                ]
            ]
        ]
    }

    private static func annotationAndFinishDeclarations() -> [[String: Any]] {
        [
            [
                "name": "annotate_box",
                "description": "Draw a glowing on-screen callout box over a UI element (normalized 0..1000 coordinates).",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "x": ["type": "NUMBER"],
                        "y": ["type": "NUMBER"],
                        "width": ["type": "NUMBER"],
                        "height": ["type": "NUMBER"],
                        "label": ["type": "STRING"]
                    ],
                    "required": ["x", "y", "width", "height"]
                ]
            ],
            [
                "name": "annotate_arrow",
                "description": "Draw an animated curved arrow pointing from (from_x, from_y) to (to_x, to_y) in normalized 0..1000 coordinates.",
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
                "name": "guided_tour",
                "description": "Smoothly glide the Kite Star across 2 to 4 relevant parts of the screen one by one, hovering over each spot with a single subtle highlight while showing a crisp, genuinely helpful 1–2 sentence callout in the compact cursor bubble. Ideal for explaining screens, reviewing work, or guiding the user visually.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "summary": ["type": "STRING", "description": "Helpful 2–3 sentence overall takeaway shown in the response card"],
                        "stops": [
                            "type": "ARRAY",
                            "items": [
                                "type": "OBJECT",
                                "properties": [
                                    "title": ["type": "STRING", "description": "Short 2–4 word spot label"],
                                    "callout": ["type": "STRING", "description": "Crisp, informative 1–2 sentence insight shown in the cursor bubble while hovering here"],
                                    "element_id": ["type": "INTEGER", "description": "Optional Accessibility #id from [Interactive UI Elements]"],
                                    "x": ["type": "NUMBER", "description": "Normalized 0..1000 left (or center x if width/height omitted)"],
                                    "y": ["type": "NUMBER", "description": "Normalized 0..1000 top (or center y if width/height omitted)"],
                                    "width": ["type": "NUMBER"],
                                    "height": ["type": "NUMBER"]
                                ],
                                "required": ["title", "callout"]
                            ]
                        ]
                    ],
                    "required": ["stops", "summary"]
                ]
            ],
            [
                "name": "show_walkthrough",
                "description": "Present an interactive step-by-step visual walkthrough (shown one clean highlighted step + directional arrow at a time) when the user asks 'walk me through…' or 'show me how step by step'.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "summary": ["type": "STRING", "description": "Brief overview of the walkthrough"],
                        "steps": [
                            "type": "ARRAY",
                            "items": [
                                "type": "OBJECT",
                                "properties": [
                                    "title": ["type": "STRING", "description": "Short 2-5 word step title"],
                                    "detail": ["type": "STRING", "description": "Clear 1-2 sentence instruction for this step"],
                                    "element_id": ["type": "INTEGER", "description": "Optional Accessibility #id from [Interactive UI Elements]"],
                                    "x": ["type": "NUMBER"],
                                    "y": ["type": "NUMBER"],
                                    "width": ["type": "NUMBER"],
                                    "height": ["type": "NUMBER"]
                                ],
                                "required": ["title", "detail"]
                            ]
                        ]
                    ],
                    "required": ["steps", "summary"]
                ]
            ],
            [
                "name": "clear_annotations",
                "description": "Clear existing on-screen annotations.",
                "parameters": ["type": "OBJECT", "properties": [:]]
            ],
            [
                "name": "finish_task",
                "description": "Call when the user's goal is complete or when you need to ask the user a question.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "summary": ["type": "STRING"]
                    ],
                    "required": ["summary"]
                ]
            ]
        ]
    }
}
