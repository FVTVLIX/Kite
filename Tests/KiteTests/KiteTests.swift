import XCTest
import CoreGraphics
@testable import KiteCore

final class KiteTests: XCTestCase {

    // MARK: - Coordinate Mapping Tests

    func testNormalizedToCGEventPointPrimaryDisplay() {
        let bounds = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let center = CoordinateMapper.toCGEventPoint(NormalizedPoint(x: 500, y: 500), displayBounds: bounds)
        XCTAssertEqual(center.x, 864, accuracy: 0.01)
        XCTAssertEqual(center.y, 558.5, accuracy: 0.01)
    }

    func testNormalizedToCGEventPointSecondaryOffsetDisplay() {
        let bounds = CGRect(x: 1920, y: -200, width: 2560, height: 1440)
        let pt = CoordinateMapper.toCGEventPoint(NormalizedPoint(x: 250, y: 750), displayBounds: bounds)
        XCTAssertEqual(pt.x, 1920 + 640, accuracy: 0.01)
        XCTAssertEqual(pt.y, -200 + 1080, accuracy: 0.01)
    }

    func testNormalizedPointClampsOutOfRangeValues() {
        let clamped = NormalizedPoint(x: -40, y: 1250)
        XCTAssertEqual(clamped.x, 0)
        XCTAssertEqual(clamped.y, 1000)
    }

    func testOverlayRectRoundTrip() {
        let canvas = CGSize(width: 1440, height: 900)
        let normRect = NormalizedRect(ymin: 100, xmin: 200, ymax: 300, xmax: 600)
        let overlay = CoordinateMapper.toOverlayRect(normRect, canvasSize: canvas)
        XCTAssertEqual(overlay.origin.x, 288, accuracy: 0.01)
        XCTAssertEqual(overlay.origin.y, 90, accuracy: 0.01)
        XCTAssertEqual(overlay.width, 576, accuracy: 0.01)
        XCTAssertEqual(overlay.height, 180, accuracy: 0.01)
    }

    // MARK: - Safety Gate Tests

    func testSafetyGateBlocksDestructiveClickIntent() {
        let settings = AppSettings()
        let action = DesktopAction(
            kind: .click(point: NormalizedPoint(x: 500, y: 500)),
            intent: "Click Purchase Now button"
        )
        let confirmation = SafetyGate.evaluate(action: action, context: nil, settings: settings)
        XCTAssertNotNil(confirmation)
        XCTAssertTrue(confirmation?.reason.contains("purchase") == true)
    }

    func testSafetyGateBlocksProtectedPasswordManagerApp() {
        let settings = AppSettings()
        let snapshot = ScreenContextSnapshot(
            jpegData: Data(),
            displayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
            scaleFactor: 2,
            activeAppName: "1Password",
            activeAppBundleID: "com.1password.1password",
            activeWindowTitle: "Vault",
            focusedElementSummary: "AXTextField",
            redactedWindowCount: 1
        )
        let action = DesktopAction(
            kind: .click(point: NormalizedPoint(x: 400, y: 400)),
            intent: "Click Copy"
        )
        let confirmation = SafetyGate.evaluate(action: action, context: snapshot, settings: settings)
        XCTAssertNotNil(confirmation)
        XCTAssertTrue(confirmation?.reason.contains("protected") == true)
    }

    func testSafetyGateAllowsHarmlessAnnotationAndNormalClick() {
        let settings = AppSettings()
        let annotate = DesktopAction(
            kind: .annotateBox(rect: NormalizedRect(x: 10, y: 10, width: 100, height: 50), label: "Delete button"),
            intent: "Highlight delete button"
        )
        XCTAssertNil(SafetyGate.evaluate(action: annotate, context: nil, settings: settings))

        let click = DesktopAction(
            kind: .click(point: NormalizedPoint(x: 120, y: 80)),
            intent: "Click New Tab"
        )
        XCTAssertNil(SafetyGate.evaluate(action: click, context: nil, settings: settings))
    }

    // MARK: - Gemini Live Protocol Tests

    func testGeminiLiveSetupPayloadStructure() throws {
        let payload = GeminiLiveClient.buildSetupPayload(
            modelResourcePath: "models/gemini-live-1",
            voiceName: "Aoede"
        )
        let setup = try XCTUnwrap(payload["setup"] as? [String: Any])
        XCTAssertEqual(setup["model"] as? String, "models/gemini-live-1")
        let tools = try XCTUnwrap(setup["tools"] as? [[String: Any]])
        let declarations = try XCTUnwrap(tools.first?["functionDeclarations"] as? [[String: Any]])
        let names = Set(declarations.compactMap { $0["name"] as? String })
        XCTAssertTrue(names.contains("highlight_region"))
        XCTAssertTrue(names.contains("point_arrow"))
        XCTAssertTrue(names.contains("perform_desktop_action"))
        XCTAssertTrue(names.contains("run_computer_use_task"))
    }

    func testGeminiLiveServerMessageParsing() throws {
        let json = """
        {
          "setupComplete": {},
          "toolCall": {
            "functionCalls": [
              {
                "id": "call_1",
                "name": "highlight_region",
                "args": { "x": 100, "y": 200, "width": 300, "height": 80, "label": "Export" }
              }
            ]
          }
        }
        """
        let events = GeminiLiveClient.parseServerMessage(data: Data(json.utf8))
        XCTAssertEqual(events.count, 2)
        if case .setupComplete = events[0] {} else { XCTFail("Expected setupComplete") }
        if case .toolCalls(let calls) = events[1] {
            XCTAssertEqual(calls.count, 1)
            XCTAssertEqual(calls[0].name, "highlight_region")
            XCTAssertEqual(calls[0].args["label"]?.stringValue, "Export")
        } else {
            XCTFail("Expected toolCalls")
        }
    }

    // MARK: - Gemini Computer Use Response Parsing Tests

    func testParseComputerUseFunctionCalls() throws {
        let responseJSON = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  { "text": "Clicking the search bar now." },
                  {
                    "functionCall": {
                      "name": "click_at",
                      "args": { "x": 450, "y": 82, "intent": "Click Search bar" }
                    }
                  },
                  {
                    "functionCall": {
                      "name": "type_text",
                      "args": { "text": "Gemini API", "press_enter": true, "intent": "Search for Gemini API" }
                    }
                  }
                ]
              }
            }
          ]
        }
        """
        let output = try GeminiComputerUseAgent.parseGenerateContentResponse(Data(responseJSON.utf8))
        XCTAssertEqual(output.text, "Clicking the search bar now.")
        XCTAssertEqual(output.actions.count, 2)
        XCTAssertEqual(output.actions[0].kind, .click(point: NormalizedPoint(x: 450, y: 82)))
        XCTAssertEqual(output.actions[1].kind, .typeText(text: "Gemini API", pressEnter: true))
    }

    // MARK: - Google Auth Endpoint Tests

    func testGoogleEndpointBuilders() throws {
        let auth = GoogleAuthManager()

        let apiCreds = GoogleRequestCredentials(
            headers: ["x-goog-api-key": "test-key"],
            queryAPIKey: "test-key",
            authMode: .apiKey,
            vertexProjectID: "",
            vertexLocation: ""
        )
        let aiStudioURL = try auth.generateContentURL(model: "gemini-2.5-flash", credentials: apiCreds)
        XCTAssertEqual(aiStudioURL.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent")

        let vertexCreds = GoogleRequestCredentials(
            headers: ["Authorization": "Bearer tok"],
            queryAPIKey: nil,
            authMode: .vertexOAuth,
            vertexProjectID: "my-gcp-proj",
            vertexLocation: "us-central1"
        )
        let vertexURL = try auth.generateContentURL(model: "gemini-2.5-flash", credentials: vertexCreds)
        XCTAssertEqual(vertexURL.absoluteString, "https://us-central1-aiplatform.googleapis.com/v1/projects/my-gcp-proj/locations/us-central1/publishers/google/models/gemini-2.5-flash:generateContent")
    }

    func testAPIKeySaveAndLoadWorksReliably() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("kite-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let auth = GoogleAuthManager(fallbackDirectory: tempDir)
        let saveRes = auth.saveAPIKeyDetailed("demo-gemini-api-key-for-unit-test")
        XCTAssertTrue(saveRes.success)
        XCTAssertEqual(auth.loadAPIKey(), "demo-gemini-api-key-for-unit-test")

        let clearRes = auth.saveAPIKeyDetailed("")
        XCTAssertTrue(clearRes.success)
        XCTAssertNil(auth.loadAPIKey())
    }

    func testParseAvailableModelsFiltersLiveAndActionModels() {
        let json = """
        {
          "models": [
            {
              "name": "models/gemini-2.5-flash",
              "supportedGenerationMethods": ["generateContent", "countTokens"]
            },
            {
              "name": "models/gemini-live-1",
              "supportedGenerationMethods": ["bidiGenerateContent"]
            },
            {
              "name": "models/gemini-embedding-001",
              "supportedGenerationMethods": ["generateContent", "embedContent"]
            }
          ]
        }
        """
        let parsed = GoogleAuthManager.parseAvailableModelsJSON(Data(json.utf8))
        XCTAssertEqual(parsed.actionModels, ["gemini-2.5-flash"])
        XCTAssertEqual(parsed.liveModels, ["gemini-live-1"])
    }

    func testCursorShakeDetectorTriggersOnRapidWiggleAndIgnoresNormalMove() {
        var detector = CursorShakeDetector()
        // Smooth horizontal glide should never trigger
        var t = 10.0
        for step in 0..<20 {
            t += 0.02
            XCTAssertFalse(detector.record(x: Double(step * 25), timestamp: t))
        }

        // Rapid back-and-forth wiggle (4 reversals > 32px each within 0.55s) should trigger
        let wigglePoints: [Double] = [500, 560, 490, 565, 485, 570]
        var triggered = false
        for x in wigglePoints {
            t += 0.05
            if detector.record(x: x, timestamp: t) {
                triggered = true
            }
        }
        XCTAssertTrue(triggered)
    }

    func testScreenContextMetadataIncludesCursorRegionAndSelectedText() {
        let snapshot = ScreenContextSnapshot(
            jpegData: Data(),
            displayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
            scaleFactor: 2,
            activeAppName: "Safari",
            activeAppBundleID: "com.apple.Safari",
            activeWindowTitle: "Docs",
            focusedElementSummary: "AXTextArea",
            selectedText: "Gemini Live API",
            cursorPoint: NormalizedPoint(x: 320, y: 410),
            croppedRegionRect: NormalizedRect(x: 100, y: 120, width: 300, height: 200),
            redactedWindowCount: 0
        )
        let block = snapshot.metadataPromptBlock
        XCTAssertTrue(block.contains("x=320, y=410"))
        XCTAssertTrue(block.contains("Gemini Live API"))
        XCTAssertTrue(block.contains("User Selected Screen Region"))
    }

    func testLegacyAppSettingsJSONDecodesWithNewDefaults() throws {
        let legacyJSON = #"{"liveModel":"gemini-live-1","actionModel":"gemini-2.5-pro"}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.actionModel, "gemini-2.5-pro")
        XCTAssertFalse(decoded.showFloatingLauncherButton)
        XCTAssertTrue(decoded.followCursorWhenActive)
        XCTAssertTrue(decoded.showCursorSpeechBubble)
        XCTAssertEqual(decoded.hudAutoHideSeconds, 12.0)
        XCTAssertEqual(decoded.bubbleAutoHideSeconds, 6.0)
    }

    @MainActor
    func testSelectSingleFocusedBoxPicksBoxClosestToCursor() {
        let farBox = DesktopAction(
            kind: .annotateBox(rect: NormalizedRect(x: 50, y: 50, width: 100, height: 60), label: "Far Sidebar"),
            intent: "Far"
        )
        let cursorBox = DesktopAction(
            kind: .annotateBox(rect: NormalizedRect(x: 420, y: 310, width: 140, height: 80), label: "Target Button"),
            intent: "Near"
        )
        let arrow = DesktopAction(
            kind: .annotateArrow(from: NormalizedPoint(x: 100, y: 100), to: NormalizedPoint(x: 450, y: 340), label: "Arrow"),
            intent: "Arrow"
        )

        let picked = KiteCoordinator.selectSingleFocusedBox(
            from: [farBox, arrow, cursorBox],
            near: NormalizedPoint(x: 480, y: 350)
        )
        XCTAssertEqual(picked?.id, cursorBox.id)
    }

    func testParseNativeMacOSActionTools() throws {
        let openApp = GeminiComputerUseAgent.parseFunctionCall(
            name: "open_app",
            args: ["name": .string("Spotify"), "intent": .string("Opening Spotify")]
        )
        XCTAssertEqual(openApp?.kind, .openApp(name: "Spotify"))

        let openURL = GeminiComputerUseAgent.parseFunctionCall(
            name: "open_url",
            args: ["url": .string("https://gemini.google.com"), "intent": .string("Opening Gemini")]
        )
        XCTAssertEqual(openURL?.kind, .openURL(url: "https://gemini.google.com"))

        let insertText = GeminiComputerUseAgent.parseFunctionCall(
            name: "insert_text",
            args: ["text": .string("Sounds great, see you at 3!"), "intent": .string("Inserting reply")]
        )
        XCTAssertEqual(insertText?.kind, .insertText(text: "Sounds great, see you at 3!"))

        let copy = GeminiComputerUseAgent.parseFunctionCall(
            name: "copy_to_clipboard",
            args: ["text": .string("Copied text"), "intent": .string("Copying")]
        )
        XCTAssertEqual(copy?.kind, .copyToClipboard(text: "Copied text"))
    }

    func testAccessibilityTreeNormalizationAndClickElementResolution() {
        let display = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let norm = AccessibilityTreeService.normalize(
            frame: CGRect(x: 800, y: 200, width: 160, height: 50),
            displayBounds: display
        )
        XCTAssertEqual(norm.x, 500, accuracy: 0.01)
        XCTAssertEqual(norm.y, 200, accuracy: 0.01)
        XCTAssertEqual(norm.width, 100, accuracy: 0.01)
        XCTAssertEqual(norm.height, 50, accuracy: 0.01)

        let el = AccessibleUIElement(id: 7, role: "AXButton", title: "Export", rect: norm)
        let promptBlock = AccessibilityTreeService.formatPromptSection(elements: [el], elementUnderCursor: el)
        XCTAssertTrue(promptBlock.contains("#7 Button \"Export\""))
        XCTAssertTrue(promptBlock.contains("Element Directly Under Cursor: Button \"Export\""))

        let resolved = GeminiComputerUseAgent.parseFunctionCall(
            name: "click_element",
            args: ["element_id": .number(7), "intent": .string("Click Export")],
            uiElements: [el]
        )
        XCTAssertEqual(resolved?.kind, .click(point: NormalizedPoint(x: 550, y: 225)))
    }

    func testSSEStreamingLineParserAndStreamURL() throws {
        let auth = GoogleAuthManager()
        let creds = GoogleRequestCredentials(
            headers: ["x-goog-api-key": "key"],
            queryAPIKey: "key",
            authMode: .apiKey,
            vertexProjectID: "",
            vertexLocation: ""
        )
        let streamURL = try auth.streamGenerateContentURL(model: "gemini-2.5-flash", credentials: creds)
        XCTAssertEqual(streamURL.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse")

        let sseLine = #"data: {"candidates":[{"content":{"parts":[{"text":"Opening Safari "}]}}]}"#
        let parsed = GeminiComputerUseAgent.parseSSEDataLine(sseLine)
        XCTAssertEqual(parsed?.text, "Opening Safari ")
        XCTAssertNil(GeminiComputerUseAgent.parseSSEDataLine("data: [DONE]"))
    }

    func testMacOSIntegrationToolsParsingAndEscaping() {
        XCTAssertEqual(
            MacOSIntegrationTools.escapeAppleScript("Hello \"World\"\nLine 2"),
            #"Hello \"World\"\nLine 2"#
        )
        XCTAssertNotNil(MacOSIntegrationTools.parseFlexibleDate("2026-12-28T15:30"))
        XCTAssertNotNil(MacOSIntegrationTools.parseFlexibleDate("2026-12-28 09:00"))

        let note = GeminiComputerUseAgent.parseFunctionCall(
            name: "create_note",
            args: ["title": .string("Ideas"), "body": .string("Build v2"), "intent": .string("Create note")]
        )
        XCTAssertEqual(note?.kind, .createNote(title: "Ideas", body: "Build v2", folder: nil))

        let reminder = GeminiComputerUseAgent.parseFunctionCall(
            name: "create_reminder",
            args: ["title": .string("Call dentist"), "intent": .string("Add reminder")]
        )
        XCTAssertEqual(reminder?.kind, .createReminder(title: "Call dentist", notes: nil, listName: nil))

        let event = GeminiComputerUseAgent.parseFunctionCall(
            name: "create_calendar_event",
            args: ["title": .string("Sync"), "start_iso": .string("2026-12-28T14:00"), "intent": .string("Schedule")]
        )
        XCTAssertEqual(event?.kind, .createCalendarEvent(title: "Sync", startISO: "2026-12-28T14:00", endISO: nil, notes: nil))

        let mail = GeminiComputerUseAgent.parseFunctionCall(
            name: "draft_email",
            args: ["to": .string("team@example.com"), "subject": .string("Update"), "body": .string("Done!"), "intent": .string("Draft")]
        )
        XCTAssertEqual(mail?.kind, .draftEmail(to: "team@example.com", subject: "Update", body: "Done!"))

        let finder = GeminiComputerUseAgent.parseFunctionCall(
            name: "reveal_in_finder",
            args: ["path": .string("~/Downloads"), "intent": .string("Open Downloads")]
        )
        XCTAssertEqual(finder?.kind, .revealInFinder(path: "~/Downloads"))

        let shortcut = GeminiComputerUseAgent.parseFunctionCall(
            name: "run_shortcut",
            args: ["name": .string("Morning Briefing"), "intent": .string("Run shortcut")]
        )
        XCTAssertEqual(shortcut?.kind, .runShortcut(name: "Morning Briefing", input: nil))
    }
}
