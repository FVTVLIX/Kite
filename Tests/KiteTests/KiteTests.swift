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
        let legacyJSON = #"{"liveModel":"gemini-live-1","actionModel":"gemini-2.5-pro","enableCursorShakeSummon":true}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.actionModel, "gemini-2.5-pro")
        XCTAssertFalse(decoded.showFloatingLauncherButton)
        XCTAssertTrue(decoded.followCursorWhenActive)
        XCTAssertTrue(decoded.showCursorSpeechBubble)
        XCTAssertTrue(decoded.autoHideOnHoverLeave)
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

    @MainActor
    func testLocalMemoryAndWorkflowPersistenceAndTriggerMatching() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-memory-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = MemoryAndWorkflowStore(storageURL: tempURL)
        // Starter workflows are seeded automatically
        XCTAssertTrue(store.workflows.contains(where: { $0.trigger == "polish" }))

        // Add, deduplicate, and forget local memories
        store.addMemory(content: "My standup is at 9:30 AM", category: "fact")
        store.addMemory(content: "my standup is at 9:30 am", category: "fact")
        XCTAssertEqual(store.memories.count, 1)

        store.addMemory(content: "Prefer concise bullet points", category: "preference")
        XCTAssertEqual(store.memories.count, 2)

        // Reload from disk to verify persistence
        let reloaded = MemoryAndWorkflowStore(storageURL: tempURL)
        XCTAssertEqual(reloaded.memories.count, 2)

        let promptSection = MemoryAndWorkflowStore.formatMemoryPromptSection(memories: reloaded.memories)
        XCTAssertTrue(promptSection.contains("[Saved User Memory"))
        XCTAssertTrue(promptSection.contains("Prefer concise bullet points"))

        let removed = reloaded.forgetMemories(matching: "standup")
        XCTAssertEqual(removed, 1)
        XCTAssertEqual(reloaded.memories.count, 1)

        // Custom workflow upsert + trigger matching (exact, /slash, extra context, {input})
        reloaded.upsertWorkflow(
            name: "Quick Email",
            trigger: "/email",
            instructions: "Draft a brief email about {input}",
            preferredMode: .auto
        )
        let match1 = MemoryAndWorkflowStore.matchWorkflow(for: "/email project launch", in: reloaded.workflows)
        XCTAssertEqual(match1?.workflow.name, "Quick Email")
        XCTAssertEqual(match1?.expandedGoal, "Draft a brief email about project launch")

        let match2 = MemoryAndWorkflowStore.matchWorkflow(for: "polish", in: reloaded.workflows)
        XCTAssertEqual(match2?.workflow.trigger, "polish")

        let match3 = MemoryAndWorkflowStore.matchWorkflow(for: "save note: include dates", in: reloaded.workflows)
        XCTAssertEqual(match3?.workflow.trigger, "save note")
        XCTAssertTrue(match3?.expandedGoal.contains("include dates") == true)
    }

    func testMemoryAndWorkflowAgentToolParsingAndPromptInjection() {
        let saveMem = GeminiComputerUseAgent.parseFunctionCall(
            name: "save_memory",
            args: [
                "content": .string("My timezone is Central Time"),
                "category": .string("fact"),
                "intent": .string("Save timezone")
            ]
        )
        XCTAssertEqual(saveMem?.kind, .saveMemory(content: "My timezone is Central Time", category: "fact"))

        let forgetMem = GeminiComputerUseAgent.parseFunctionCall(
            name: "forget_memory",
            args: ["query": .string("timezone"), "intent": .string("Forget timezone")]
        )
        XCTAssertEqual(forgetMem?.kind, .forgetMemory(query: "timezone"))

        let saveWf = GeminiComputerUseAgent.parseFunctionCall(
            name: "save_workflow",
            args: [
                "name": .string("Morning Prep"),
                "trigger": .string("morning"),
                "instructions": .string("Open Mail and Calendar"),
                "mode": .string("automate"),
                "intent": .string("Save Morning Prep workflow")
            ]
        )
        XCTAssertEqual(
            saveWf?.kind,
            .saveWorkflow(name: "Morning Prep", trigger: "morning", instructions: "Open Mail and Calendar", mode: .computerUse)
        )

        let snap = ScreenContextSnapshot(
            jpegData: Data([0x01]),
            displayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
            scaleFactor: 2.0,
            activeAppName: "Safari",
            activeAppBundleID: "com.apple.Safari",
            activeWindowTitle: "Docs",
            focusedElementSummary: "",
            redactedWindowCount: 0
        )
        let body = GeminiComputerUseAgent.buildGenerateContentBody(
            goal: "Summarize this",
            mode: .auto,
            snapshot: snap,
            history: [],
            apiMode: .structuredTools,
            memoryContext: "[Saved User Memory]\n- [preference] Prefer 3 bullets"
        )
        let contents = body["contents"] as? [[String: Any]]
        let parts = contents?.first?["parts"] as? [[String: Any]]
        let userText = parts?.first?["text"] as? String ?? ""
        XCTAssertTrue(userText.contains("Prefer 3 bullets"))
    }

    func testBrowserContextURLSanitizationAndDetection() {
        XCTAssertTrue(BrowserContextService.isBrowser(bundleID: "com.apple.Safari"))
        XCTAssertTrue(BrowserContextService.isBrowser(bundleID: "com.google.Chrome"))
        XCTAssertTrue(BrowserContextService.isBrowser(bundleID: "company.thebrowser.Browser"))
        XCTAssertFalse(BrowserContextService.isBrowser(bundleID: "com.apple.Notes"))

        // Bare domain from address bar gets normalized
        XCTAssertEqual(
            BrowserContextService.sanitizeURLString("github.com/FVTVLIX/Kite"),
            "https://github.com/FVTVLIX/Kite"
        )

        // Sensitive query parameters and credentials are redacted; safe parameters remain
        let sanitized = BrowserContextService.sanitizeURLString(
            "https://alice:secret@example.com/callback?tab=docs&token=abc123&code=xyz999"
        )
        XCTAssertNotNil(sanitized)
        XCTAssertFalse(sanitized!.contains("alice"))
        XCTAssertFalse(sanitized!.contains("secret"))
        XCTAssertFalse(sanitized!.contains("abc123"))
        XCTAssertFalse(sanitized!.contains("xyz999"))
        XCTAssertTrue(sanitized!.contains("tab=docs"))
        XCTAssertTrue(sanitized!.contains("token=REDACTED"))

        // Non-web schemes rejected
        XCTAssertNil(BrowserContextService.sanitizeURLString("javascript:alert(1)"))
        XCTAssertNil(BrowserContextService.sanitizeURLString("file:///etc/passwd"))

        let snap = ScreenContextSnapshot(
            jpegData: Data([0x01]),
            displayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
            scaleFactor: 2.0,
            activeAppName: "Safari",
            activeAppBundleID: "com.apple.Safari",
            activeWindowTitle: "Kite Repo",
            activeBrowserURL: "https://github.com/FVTVLIX/Kite",
            focusedElementSummary: "",
            redactedWindowCount: 0
        )
        XCTAssertTrue(snap.metadataPromptBlock.contains("Active Browser URL: https://github.com/FVTVLIX/Kite"))
    }

    @MainActor
    func testWalkthroughToolParsingAndStepNavigation() {
        let el = AccessibleUIElement(
            id: 3,
            role: "AXButton",
            title: "Export",
            rect: NormalizedRect(x: 700, y: 120, width: 80, height: 34)
        )
        let action = GeminiComputerUseAgent.parseFunctionCall(
            name: "show_walkthrough",
            args: [
                "summary": .string("How to export your project"),
                "steps": .array([
                    .object([
                        "title": .string("Open Export"),
                        "detail": .string("Click the Export button in the top toolbar."),
                        "element_id": .number(3)
                    ]),
                    .object([
                        "title": .string("Choose Format"),
                        "detail": .string("Select PDF and click Save."),
                        "x": .number(400),
                        "y": .number(420),
                        "width": .number(200),
                        "height": .number(60)
                    ])
                ])
            ],
            uiElements: [el]
        )

        guard case .showWalkthrough(let steps, let summary) = action?.kind else {
            return XCTFail("Expected .showWalkthrough action")
        }
        XCTAssertEqual(summary, "How to export your project")
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].rect, el.rect)
        XCTAssertNotNil(steps[0].arrowFrom)
        XCTAssertNotNil(steps[0].arrowTo)
        XCTAssertEqual(steps[1].stepNumber, 2)

        let coord = KiteCoordinator()
        coord.startWalkthrough(steps, summary: summary)
        XCTAssertEqual(coord.activeWalkthroughSteps.count, 2)
        XCTAssertEqual(coord.currentWalkthroughIndex, 0)
        // Shows only Step 1's box + arrow (never dumps all steps at once!)
        XCTAssertEqual(coord.annotations.filter { $0.kind == .box }.count, 1)
        XCTAssertEqual(coord.annotations.filter { $0.kind == .arrow }.count, 1)
        XCTAssertTrue(coord.cursorBubbleText.contains("Step 1/2"))

        coord.nextWalkthroughStep()
        XCTAssertEqual(coord.currentWalkthroughIndex, 1)
        XCTAssertTrue(coord.cursorBubbleText.contains("Step 2/2"))

        coord.previousWalkthroughStep()
        XCTAssertEqual(coord.currentWalkthroughIndex, 0)

        coord.finishWalkthrough()
        XCTAssertTrue(coord.activeWalkthroughSteps.isEmpty)
        XCTAssertTrue(coord.annotations.isEmpty)
    }

    func testReleaseUpdateCheckerVersionComparisonAndJSONParsing() throws {
        XCTAssertEqual(ReleaseUpdateChecker.compareVersions("v0.3.0-alpha", "0.2.0-alpha"), 1)
        XCTAssertEqual(ReleaseUpdateChecker.compareVersions("0.3.0", "0.3.0-alpha"), 1)
        XCTAssertEqual(ReleaseUpdateChecker.compareVersions("0.3.0-beta", "0.3.0-alpha"), 1)
        XCTAssertEqual(ReleaseUpdateChecker.compareVersions("v0.3.0-alpha", "0.3.0-alpha"), 0)
        XCTAssertEqual(ReleaseUpdateChecker.compareVersions("0.2.0-alpha", "0.3.0-alpha"), -1)

        let payload = """
        [
          {
            "tag_name": "v0.4.0-alpha",
            "name": "Kite v0.4.0-alpha",
            "html_url": "https://github.com/FVTVLIX/Kite/releases/tag/v0.4.0-alpha",
            "prerelease": true,
            "draft": false,
            "body": "New features!",
            "assets": [
              {
                "name": "Kite-v0.4.0-alpha-macos.dmg",
                "browser_download_url": "https://github.com/FVTVLIX/Kite/releases/download/v0.4.0-alpha/Kite-v0.4.0-alpha-macos.dmg"
              }
            ]
          },
          {
            "tag_name": "v0.9.0-draft",
            "name": "Draft",
            "html_url": "https://github.com/FVTVLIX/Kite/releases/tag/v0.9.0-draft",
            "prerelease": true,
            "draft": true,
            "assets": []
          }
        ]
        """.data(using: .utf8)!

        let releases = ReleaseUpdateChecker.parseReleasesJSON(payload)
        XCTAssertEqual(releases.count, 1)
        XCTAssertEqual(releases.first?.tagName, "v0.4.0-alpha")
        XCTAssertEqual(
            releases.first?.dmgDownloadURL?.absoluteString,
            "https://github.com/FVTVLIX/Kite/releases/download/v0.4.0-alpha/Kite-v0.4.0-alpha-macos.dmg"
        )

        let update = ReleaseUpdateChecker.latestUpdate(from: releases, currentVersion: "0.3.0-alpha")
        XCTAssertEqual(update?.tagName, "v0.4.0-alpha")
        XCTAssertNil(ReleaseUpdateChecker.latestUpdate(from: releases, currentVersion: "0.4.0-alpha"))
        XCTAssertNil(ReleaseUpdateChecker.latestUpdate(from: releases, currentVersion: "0.3.0-alpha", includePrereleases: false))
    }

    func testSSEParserSkipsThoughtPartsAndUsesHigherOutputBudget() {
        let sseWithThought = #"data: {"candidates":[{"content":{"parts":[{"text":"Internal reasoning...","thought":true},{"text":"I see Safari open to GitHub."}]}}]}"#
        let parsed = GeminiComputerUseAgent.parseSSEDataLine(sseWithThought)
        XCTAssertEqual(parsed?.text, "I see Safari open to GitHub.")

        let snap = ScreenContextSnapshot(
            jpegData: Data([0x01]),
            displayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
            scaleFactor: 2.0,
            activeAppName: "Safari",
            activeAppBundleID: "com.apple.Safari",
            activeWindowTitle: "Home",
            focusedElementSummary: "",
            redactedWindowCount: 0
        )
        let body = GeminiComputerUseAgent.buildGenerateContentBody(
            goal: "What do you see?",
            mode: .auto,
            snapshot: snap,
            history: [],
            apiMode: .structuredTools
        )
        let genConfig = body["generationConfig"] as? [String: Any]
        XCTAssertEqual(genConfig?["maxOutputTokens"] as? Int, 2048)
    }

    @MainActor
    func testStarWindowExpandsAndShrinksWithoutNSHostingViewClamping() {
        let coord = KiteCoordinator()
        let controller = OverlayWindowController(coordinator: coord, onOpenSettings: {})

        coord.isStarVisible = true
        coord.cursorBubbleText = ""
        coord.state = .summoned
        controller.syncDynamicWindows()
        XCTAssertEqual(controller.debugStarWindowFrame?.size, KiteCursorStarView.compactSize)

        // When a reply streams in, starWindow must expand to full bubble size (never clamped at 48x48!)
        coord.cursorBubbleText = "I see your browser showing the Kite repository."
        controller.syncDynamicWindows()
        XCTAssertEqual(controller.debugStarWindowFrame?.size, KiteCursorStarView.expandedSize)

        // After bubble hides, starWindow shrinks cleanly back to compact 48x48
        coord.cursorBubbleText = ""
        coord.state = .summoned
        controller.syncDynamicWindows()
        XCTAssertEqual(controller.debugStarWindowFrame?.size, KiteCursorStarView.compactSize)
    }

    @MainActor
    func testGuidedTourParsingDwellAndLifecycle() {
        let el = AccessibleUIElement(
            id: 5,
            role: "AXButton",
            title: "Create Pull Request",
            rect: NormalizedRect(x: 680, y: 180, width: 140, height: 34)
        )

        let action = GeminiComputerUseAgent.parseFunctionCall(
            name: "guided_tour",
            args: [
                "summary": .string("Your GitHub PR is ready to create once you check the diff."),
                "stops": .array([
                    .object([
                        "title": .string("PR Button"),
                        "callout": .string("Click here when you're ready to open the pull request."),
                        "element_id": .number(5)
                    ]),
                    .object([
                        "title": .string("Diff Viewer"),
                        "callout": .string("Two files changed—everything compiles cleanly."),
                        "x": .number(120),
                        "y": .number(320),
                        "width": .number(520),
                        "height": .number(280)
                    ])
                ])
            ],
            uiElements: [el]
        )

        guard case .guidedTour(let stops, let summary) = action?.kind else {
            return XCTFail("Expected .guidedTour action")
        }
        XCTAssertEqual(stops.count, 2)
        XCTAssertEqual(stops[0].rect, el.rect)
        XCTAssertEqual(stops[0].point, el.center)
        XCTAssertTrue(stops[0].dwellSeconds >= 3.0 && stops[0].dwellSeconds <= 5.8)
        XCTAssertTrue(summary.contains("GitHub PR"))

        let coord = KiteCoordinator()
        coord.startGuidedTour(stops, summary: summary)
        XCTAssertTrue(coord.isGuidedTourActive)
        XCTAssertTrue(coord.isAutopilotActive)
        XCTAssertEqual(coord.guidedTourTotal, 2)
        XCTAssertEqual(coord.lastAssistantMessage, summary)

        coord.stopGuidedTour(returnToCursor: false)
        XCTAssertFalse(coord.isGuidedTourActive)
        XCTAssertFalse(coord.isAutopilotActive)
        XCTAssertTrue(coord.annotations.isEmpty)
    }

    @MainActor
    func testBox2DGroundingAndContextualNotchChatWithPersistentSlides() {
        // Verify Gemini native box_2d [ymin, xmin, ymax, xmax] -> NormalizedRect
        let parsed = NormalizedRect(box2D: [100, 200, 350, 650])
        XCTAssertEqual(parsed, NormalizedRect(x: 200, y: 100, width: 450, height: 250))

        let boxAction = GeminiComputerUseAgent.parseFunctionCall(
            name: "annotate_box",
            args: [
                "box_2d": .array([.number(120), .number(80), .number(220), .number(380)]),
                "label": .string("Search Bar")
            ]
        )
        XCTAssertEqual(
            boxAction?.kind,
            .annotateBox(rect: NormalizedRect(x: 80, y: 120, width: 300, height: 100), label: "Search Bar")
        )

        let tourAction = GeminiComputerUseAgent.parseFunctionCall(
            name: "guided_tour",
            args: [
                "summary": .string("Overview of your dashboard"),
                "stops": .array([
                    .object([
                        "title": .string("Sidebar"),
                        "callout": .string("Switch workspaces from the left sidebar."),
                        "box_2d": .array([.number(60), .number(10), .number(900), .number(180)])
                    ]),
                    .object([
                        "title": .string("Deploy Button"),
                        "callout": .string("Triggers a fresh production build."),
                        "box_2d": .array([.number(40), .number(820), .number(90), .number(960)])
                    ])
                ])
            ]
        )
        guard case .guidedTour(let stops, let summary) = tourAction?.kind else {
            return XCTFail("Expected .guidedTour")
        }
        XCTAssertEqual(stops[0].rect, NormalizedRect(x: 10, y: 60, width: 170, height: 840))
        XCTAssertEqual(stops[1].rect, NormalizedRect(x: 820, y: 40, width: 140, height: 50))

        // Verify persistent slides inside Notch Chat + multi-turn conversation context + clickable replay
        let coord = KiteCoordinator()
        coord.chatMessages.append(KiteChatMessage(role: .user, text: "What's on my screen?"))
        coord.startGuidedTour(stops, summary: summary)
        XCTAssertEqual(coord.chatMessages.count, 2)
        XCTAssertEqual(coord.chatMessages.last?.tourStops.count, 2)

        // Add follow-up question and verify prior turns + slide details are included in conversation context
        coord.chatMessages.append(KiteChatMessage(role: .user, text: "Tell me more about the Deploy Button"))
        let contextLines = coord.buildConversationContext()
        XCTAssertTrue(contextLines.contains(where: { $0.contains("What's on my screen?") }))
        XCTAssertTrue(contextLines.contains(where: { $0.contains("Deploy Button") }))

        // Clicking an earlier slide re-focuses & re-highlights that exact spot
        coord.focusTourStop(stops[0])
        XCTAssertEqual(coord.activeHighlightedSlideID, stops[0].id)
        XCTAssertEqual(coord.annotations.first?.rect, stops[0].rect)
        XCTAssertEqual(coord.cursorBubbleText, stops[0].callout)

        coord.startNewChat()
        XCTAssertTrue(coord.chatMessages.isEmpty)
        XCTAssertTrue(coord.annotations.isEmpty)
    }

    @MainActor
    func testAnchorHoldAndSmoothReturnToCursorLifecycle() async {
        let coord = KiteCoordinator()
        var emittedPoints: [NSPoint] = []
        coord.onStarScreenPointChanged = { pt in
            emittedPoints.append(pt)
        }

        coord.anchorStarAtTarget(holdSeconds: 2.5)
        XCTAssertTrue(coord.isAutopilotActive)

        coord.smoothReturnStarToCursor(duration: 0.18)
        XCTAssertTrue(coord.isAutopilotActive)
        try? await Task.sleep(nanoseconds: 280_000_000)

        XCTAssertFalse(coord.isAutopilotActive)
        XCTAssertFalse(emittedPoints.isEmpty)
    }

    func testSmartContextSuggestionsAdaptToActiveAppAndRegion() {
        let browserChips = SmartContextSuggestions.chips(forAppName: "Google Chrome")
        XCTAssertEqual(browserChips.count, 3)
        XCTAssertEqual(browserChips.first?.title, "Tour Page")

        let devChips = SmartContextSuggestions.chips(forAppName: "Xcode")
        XCTAssertEqual(devChips.first?.title, "Spot Issue")

        let mailChips = SmartContextSuggestions.chips(forAppName: "Mail")
        XCTAssertEqual(mailChips.first?.title, "Draft Reply")

        let regionChips = SmartContextSuggestions.chips(forAppName: "Safari", hasSelectedRegion: true)
        XCTAssertEqual(regionChips.first?.title, "Explain Area")
    }

    @MainActor
    func testWorkflowHotkeyUniquenessAndLegacyDecoding() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-wf-hk-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = MemoryAndWorkflowStore(storageURL: tempURL)
        let wf1 = store.upsertWorkflow(name: "Morning", trigger: "morning", instructions: "Open Calendar", hotkeyDigit: 1)
        let wf2 = store.upsertWorkflow(name: "Focus", trigger: "focus", instructions: "Pause music", hotkeyDigit: 1)

        // Assigning ⌥1 to wf2 clears ⌥1 from wf1 so hotkeys never conflict
        XCTAssertEqual(store.workflow(forHotkeyDigit: 1)?.id, wf2?.id)
        XCTAssertNil(store.workflows.first(where: { $0.id == wf1?.id })?.hotkeyDigit)

        // Legacy JSON without hotkeyDigit decodes cleanly
        let legacyJSON = #"{"name":"Old","trigger":"old","instructions":"Do thing","preferredMode":"Smart Auto"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(KiteWorkflow.self, from: legacyJSON)
        XCTAssertNil(decoded.hotkeyDigit)
        XCTAssertEqual(decoded.trigger, "old")
    }

    func testRicherMacOSIntegrationsToolParsingAndPerceptualHash() {
        let media = GeminiComputerUseAgent.parseFunctionCall(
            name: "control_media",
            args: ["command": .string("pause"), "app": .string("Spotify"), "intent": .string("Pause Spotify")]
        )
        XCTAssertEqual(media?.kind, .controlMedia(command: "pause", app: "Spotify"))

        let msg = GeminiComputerUseAgent.parseFunctionCall(
            name: "draft_message",
            args: ["recipient": .string("555-0100"), "body": .string("On my way!"), "intent": .string("Draft text")]
        )
        XCTAssertEqual(msg?.kind, .draftMessage(recipient: "555-0100", body: "On my way!"))

        let tabs = GeminiComputerUseAgent.parseFunctionCall(
            name: "browser_tabs",
            args: ["action": .string("list"), "intent": .string("List browser tabs")]
        )
        XCTAssertEqual(tabs?.kind, .browserTabs(action: "list", url: nil))

        // Verify perceptual hash detects real visual difference between distinct images
        let imgA = makeTestCGImage(leftWhite: true)
        let imgB = makeTestCGImage(leftWhite: false)
        let hashA1 = ScreenContextService.perceptualHash(of: imgA)
        let hashA2 = ScreenContextService.perceptualHash(of: imgA)
        let hashB = ScreenContextService.perceptualHash(of: imgB)
        XCTAssertEqual(ScreenContextService.hammingDistance(hashA1, hashA2), 0)
        XCTAssertGreaterThan(ScreenContextService.hammingDistance(hashA1, hashB), 10)
    }

    private func makeTestCGImage(leftWhite: Bool) -> CGImage {
        let w = 32, h = 32
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(leftWhite ? CGColor(red: 1, green: 1, blue: 1, alpha: 1) : CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        ctx.setFillColor(leftWhite ? CGColor(red: 0, green: 0, blue: 0, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
        return ctx.makeImage()!
    }

    @MainActor
    func testNotchHotZoneGeometryAndPresentationTransitions() {
        let notchedFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notchedVisible = CGRect(x: 0, y: 0, width: 1512, height: 945)

        // Center of physical MacBook notch triggers
        XCTAssertTrue(KiteCoordinator.isPointInNotchHotZone(
            NSPoint(x: 756, y: 970),
            screenFrame: notchedFrame,
            visibleFrame: notchedVisible,
            hasPhysicalNotch: true
        ))
        // Far left/right menu bar items do NOT trigger
        XCTAssertFalse(KiteCoordinator.isPointInNotchHotZone(
            NSPoint(x: 120, y: 970),
            screenFrame: notchedFrame,
            visibleFrame: notchedVisible,
            hasPhysicalNotch: true
        ))
        XCTAssertFalse(KiteCoordinator.isPointInNotchHotZone(
            NSPoint(x: 1420, y: 970),
            screenFrame: notchedFrame,
            visibleFrame: notchedVisible,
            hasPhysicalNotch: true
        ))
        // Middle of screen does NOT trigger
        XCTAssertFalse(KiteCoordinator.isPointInNotchHotZone(
            NSPoint(x: 756, y: 500),
            screenFrame: notchedFrame,
            visibleFrame: notchedVisible,
            hasPhysicalNotch: true
        ))

        // External flat display: top 14pt center triggers
        let flatFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let flatVisible = CGRect(x: 0, y: 0, width: 1920, height: 1055)
        XCTAssertTrue(KiteCoordinator.isPointInNotchHotZone(
            NSPoint(x: 960, y: 1076),
            screenFrame: flatFrame,
            visibleFrame: flatVisible,
            hasPhysicalNotch: false
        ))
        XCTAssertFalse(KiteCoordinator.isPointInNotchHotZone(
            NSPoint(x: 960, y: 1050),
            screenFrame: flatFrame,
            visibleFrame: flatVisible,
            hasPhysicalNotch: false
        ))

        // Presentation state machine: .hidden -> .peeking -> .expanded (first click) -> .hidden
        let coord = KiteCoordinator()
        XCTAssertEqual(coord.notchPresentation, .hidden)
        coord.peekNotch()
        XCTAssertEqual(coord.notchPresentation, .peeking)
        XCTAssertFalse(coord.isSummoned)

        coord.engageNotchChatFromPeek()
        XCTAssertEqual(coord.notchPresentation, .expanded)
        XCTAssertTrue(coord.isSummoned)

        coord.dismiss()
        XCTAssertEqual(coord.notchPresentation, .hidden)
        XCTAssertFalse(coord.isSummoned)

        // Typing directly on hover promotes .peeking -> .expanded and prevents accidental hover-retract
        coord.peekNotch()
        XCTAssertEqual(coord.notchPresentation, .peeking)
        coord.promptText = "summarize this"
        coord.noteHUDInteraction()
        XCTAssertEqual(coord.notchPresentation, .expanded)
        coord.retractNotchFromPeek()
        XCTAssertEqual(coord.notchPresentation, .expanded)
        coord.promptText = ""
        coord.dismiss()

        // Pinning prevents peek retract until unpinned
        coord.peekNotch()
        coord.toggleNotchPinned()
        XCTAssertTrue(coord.isNotchPinned)
        XCTAssertEqual(coord.notchPresentation, .expanded)
        coord.retractNotchFromPeek()
        XCTAssertEqual(coord.notchPresentation, .expanded)
        coord.isNotchPinned = false
        coord.dismiss()
        XCTAssertEqual(coord.notchPresentation, .hidden)

        // Verify OverlayWindowController pre-warms hudPanel invisibly at exact NotchSizePreset width
        // (eliminating the 1-frame stale/wrong-size flash on very first peek)
        let controller = OverlayWindowController(coordinator: coord, onOpenSettings: {})
        let expectedWidth = coord.settings.notchSize.panelWidth
        XCTAssertEqual(controller.debugHUDPanelFrame?.width ?? 0, expectedWidth, accuracy: 0.5)
        XCTAssertEqual(controller.debugHUDPanelAlpha ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(controller.debugHUDAnimationBehavior, NSWindow.AnimationBehavior.none)
        XCTAssertEqual(controller.debugHUDIsRestorable, false)

        controller.setNotchPresentation(.peeking)
        let peekFrame = controller.debugHUDPanelFrame
        let peekContentSize = controller.debugHUDContentViewSize
        XCTAssertNotNil(peekFrame)
        XCTAssertEqual(peekFrame?.width ?? 0, expectedWidth, accuracy: 0.5)
        XCTAssertEqual(peekContentSize?.width ?? 0, expectedWidth, accuracy: 0.5)
        XCTAssertEqual(controller.debugHUDPanelAlpha ?? -1, 0, accuracy: 0.01)

        controller.setNotchPresentation(.expanded)
        let expandedFrame = controller.debugHUDPanelFrame
        XCTAssertEqual(expandedFrame?.width ?? 0, peekFrame?.width ?? -1, accuracy: 0.5)
        XCTAssertEqual(expandedFrame?.height ?? 0, peekFrame?.height ?? -1, accuracy: 0.5)

        coord.settings.notchSize = .wide
        controller.repositionHUDForSettingsChange()
        XCTAssertEqual(controller.debugHUDPanelFrame?.width ?? 0, NotchSizePreset.wide.panelWidth, accuracy: 0.5)

        controller.setNotchPresentation(.hidden)
    }

    func testMediaNowPlayingParserAndConcaveNotchIslandShape() {
        let playing = MediaNowPlayingService.parseDelimitedPlayerOutput(
            "playing|||Midnight City|||M83|||Hurry Up, We're Dreaming",
            appName: "Spotify"
        )
        XCTAssertEqual(playing?.title, "Midnight City")
        XCTAssertEqual(playing?.artist, "M83")
        XCTAssertEqual(playing?.appName, "Spotify")
        XCTAssertEqual(playing?.isPlaying, true)

        let paused = MediaNowPlayingService.parseDelimitedPlayerOutput(
            "paused|||Starboy|||The Weeknd|||Starboy",
            appName: "Music"
        )
        XCTAssertEqual(paused?.isPlaying, false)
        XCTAssertNil(MediaNowPlayingService.parseDelimitedPlayerOutput("", appName: "Spotify"))

        let shape = NotchIslandShape(topEarRadius: 16, topCornerRadius: 0, bottomCornerRadius: 30)
        let path = shape.path(in: CGRect(x: 0, y: 0, width: 552, height: 320))
        XCTAssertFalse(path.isEmpty)
        XCTAssertEqual(path.boundingRect.width, 552, accuracy: 1.0)
        XCTAssertEqual(path.boundingRect.height, 320, accuracy: 1.0)

        var animShape = shape
        XCTAssertEqual(animShape.animatableData.first, 16)
        XCTAssertEqual(animShape.animatableData.second, 30)
        animShape.animatableData.first = 8
        animShape.animatableData.second = 11
        XCTAssertEqual(animShape.topEarRadius, 8)
        XCTAssertEqual(animShape.bottomCornerRadius, 11)

        XCTAssertEqual(
            KiteHUDView.closedShellSize(hasPhysicalNotch: true, notchCutoutWidth: 220, notchHeight: 39),
            CGSize(width: 236, height: 39)
        )
        XCTAssertEqual(
            KiteHUDView.closedShellSize(hasPhysicalNotch: false, notchCutoutWidth: 220, notchHeight: 0),
            CGSize(width: 176, height: 28)
        )
    }

    func testNotchAttachmentLoadingAndMultimodalRequestParts() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-attach-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Text/source file attachment
        let swiftURL = tempDir.appendingPathComponent("Sample.swift")
        try "let answer = 42\nprint(answer)".write(to: swiftURL, atomically: true, encoding: .utf8)
        let textAttachment = try XCTUnwrap(NotchAttachment.load(from: swiftURL))
        XCTAssertEqual(textAttachment.kind, .text)
        XCTAssertEqual(textAttachment.name, "Sample.swift")
        XCTAssertNil(textAttachment.inlineData)
        XCTAssertTrue(textAttachment.textContent?.contains("let answer = 42") == true)

        // 2. PNG image attachment converts cleanly to JPEG inlineData
        let cgImg = makeTestCGImage(leftWhite: true)
        let rep = NSBitmapImageRep(cgImage: cgImg)
        let pngData = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let pngURL = tempDir.appendingPathComponent("preview.png")
        try pngData.write(to: pngURL)
        let imgAttachment = try XCTUnwrap(NotchAttachment.load(from: pngURL))
        XCTAssertEqual(imgAttachment.kind, .image)
        XCTAssertEqual(imgAttachment.mimeType, "image/jpeg")
        XCTAssertNotNil(imgAttachment.inlineData)
        XCTAssertGreaterThan(imgAttachment.inlineData?.count ?? 0, 0)

        // 3. Verify Gemini request body appends both text and image attachment parts
        let snapshot = ScreenContextSnapshot(
            jpegData: Data([0xFF, 0xD8, 0xFF]),
            displayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
            scaleFactor: 2,
            activeAppName: "Finder",
            activeAppBundleID: "com.apple.finder",
            activeWindowTitle: "Downloads",
            focusedElementSummary: "",
            redactedWindowCount: 0
        )
        let body = GeminiComputerUseAgent.buildGenerateContentBody(
            goal: "Review these files",
            mode: .guide,
            snapshot: snapshot,
            history: [],
            apiMode: .structuredTools,
            attachments: [textAttachment, imgAttachment]
        )
        let contents = try XCTUnwrap(body["contents"] as? [[String: Any]])
        let parts = try XCTUnwrap(contents.first?["parts"] as? [[String: Any]])
        let textParts = parts.compactMap { $0["text"] as? String }
        let inlineParts = parts.compactMap { $0["inlineData"] as? [String: Any] }

        XCTAssertTrue(textParts.contains(where: { $0.contains("[Attached File: Sample.swift]") && $0.contains("let answer = 42") }))
        XCTAssertTrue(textParts.contains(where: { $0.contains("[Attached image: preview.png]") }))
        XCTAssertEqual(inlineParts.count, 2) // screenshot + dropped image
        XCTAssertEqual(inlineParts.last?["mimeType"] as? String, "image/jpeg")
    }

    @MainActor
    func testChatHistoryStorePersistsAndClearsSecurely() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-chat-history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = ChatHistoryStore(storageURL: tempURL)
        XCTAssertTrue(store.load().isEmpty)

        let tourStop = GuidedTourStop(
            title: "Build Button",
            callout: "Click here to compile your project.",
            point: NormalizedPoint(x: 120, y: 80),
            rect: NormalizedRect(x: 100, y: 60, width: 40, height: 40)
        )
        let userMsg = KiteChatMessage(
            role: .user,
            text: "Review this screenshot",
            attachmentNames: ["preview.png", "Sample.swift"]
        )
        let assistantMsg = KiteChatMessage(
            role: .assistant,
            text: "Here's what I found.",
            tourStops: [tourStop]
        )

        store.save([userMsg, assistantMsg])

        // Verify owner-only 0600 POSIX permissions
        let attrs = try FileManager.default.attributesOfItem(atPath: tempURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)

        // Reload in a fresh store instance
        let reloaded = ChatHistoryStore(storageURL: tempURL).load()
        XCTAssertEqual(reloaded.count, 2)
        XCTAssertEqual(reloaded[0].text, "Review this screenshot")
        XCTAssertEqual(reloaded[0].attachmentNames, ["preview.png", "Sample.swift"])
        XCTAssertEqual(reloaded[1].text, "Here's what I found.")
        XCTAssertEqual(reloaded[1].tourStops.first?.title, "Build Button")

        // Clear removes file and returns empty on reload
        store.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempURL.path))
        XCTAssertTrue(ChatHistoryStore(storageURL: tempURL).load().isEmpty)
    }

    func testMarkdownMessageParserHandlesHeadingsListsCodeBlocksAndStreamingFence() {
        let richSample = """
        # Title
        ## Subtitle

        Check **bold** and `inline`.

        - bullet
        * bullet2
        1. first
        2. second
        > quoted note

        ```swift
        let x = 1
        print(x)
        ```
        """

        let blocks = MarkdownMessageParser.parse(richSample)
        XCTAssertEqual(blocks, [
            .heading(id: 0, level: 1, text: "Title"),
            .heading(id: 1, level: 2, text: "Subtitle"),
            .paragraph(id: 2, text: "Check **bold** and `inline`."),
            .bulletItem(id: 3, text: "bullet"),
            .bulletItem(id: 4, text: "bullet2"),
            .numberedItem(id: 5, number: "1", text: "first"),
            .numberedItem(id: 6, number: "2", text: "second"),
            .blockquote(id: 7, text: "quoted note"),
            .codeBlock(id: 8, language: "swift", code: "let x = 1\nprint(x)")
        ])

        let streamingSample = "Here is code:\n```python\ndef hi():\n    return 42"
        let streamingBlocks = MarkdownMessageParser.parse(streamingSample)
        XCTAssertEqual(streamingBlocks, [
            .paragraph(id: 0, text: "Here is code:"),
            .codeBlock(id: 1, language: "python", code: "def hi():\n    return 42")
        ])
    }

    @MainActor
    func testNotchLiveActivityDerivationAndWindowVisibility() {
        let coord = KiteCoordinator()
        let controller = OverlayWindowController(coordinator: coord, onOpenSettings: {})

        // Dormant & hidden -> no live activity
        XCTAssertEqual(coord.notchPresentation, .hidden)
        XCTAssertNil(coord.activeNotchLiveActivity)
        controller.syncDynamicWindows()
        XCTAssertFalse(controller.debugLiveActivityVisible)

        // Thinking while hidden -> live activity visible
        coord.state = .thinking("Analyzing…")
        XCTAssertEqual(coord.activeNotchLiveActivity, .thinking("Analyzing…"))
        controller.syncDynamicWindows()
        XCTAssertTrue(controller.debugLiveActivityVisible)

        // Dictating takes priority as .listening
        coord.isDictating = true
        XCTAssertEqual(coord.activeNotchLiveActivity, .listening)
        coord.isDictating = false

        // Acting reports step count
        coord.activeAutomationStep = 2
        coord.state = .acting(intent: "Click Save")
        XCTAssertEqual(coord.activeNotchLiveActivity, .acting(step: 2, intent: "Click Save"))

        // Guided tour reports 1-based index/total
        coord.state = .guiding("Touring")
        coord.isGuidedTourActive = true
        coord.guidedTourIndex = 1
        coord.guidedTourTotal = 4
        coord.guidedTourCurrentTitle = "Toolbar"
        XCTAssertEqual(coord.activeNotchLiveActivity, .tour(index: 2, total: 4, title: "Toolbar"))
        coord.isGuidedTourActive = false

        // Speaking state
        coord.state = .summoned
        coord.isSpeakingReply = true
        XCTAssertEqual(coord.activeNotchLiveActivity, .speaking)
        coord.isSpeakingReply = false

        // Opening notch (peeking / expanded) immediately suppresses live activity wings
        coord.state = .thinking("Working")
        coord.notchPresentation = .peeking
        XCTAssertNil(coord.activeNotchLiveActivity)
        controller.setNotchPresentation(.peeking)
        XCTAssertFalse(controller.debugLiveActivityVisible)

        coord.notchPresentation = .expanded
        XCTAssertNil(coord.activeNotchLiveActivity)
        controller.setNotchPresentation(.expanded)
        XCTAssertFalse(controller.debugLiveActivityVisible)

        // Disabling setting suppresses live activity even when hidden & thinking
        coord.notchPresentation = .hidden
        controller.setNotchPresentation(.hidden)
        coord.settings.enableLiveNotchActivity = false
        XCTAssertNil(coord.activeNotchLiveActivity)
        controller.syncDynamicWindows()
        XCTAssertFalse(controller.debugLiveActivityVisible)

        // Back to dormant -> hidden
        coord.settings.enableLiveNotchActivity = true
        coord.state = .dormant
        XCTAssertNil(coord.activeNotchLiveActivity)
        controller.syncDynamicWindows()
        XCTAssertFalse(controller.debugLiveActivityVisible)
    }

    @MainActor
    func testNotchShelfStoreParksDeduplicatesPersistsAndCleansManagedCopies() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-shelf-unit-\(UUID().uuidString)", isDirectory: true)
        let managedDir = tempDir.appendingPathComponent("ShelfFiles", isDirectory: true)
        let storageURL = tempDir.appendingPathComponent("file_shelf.json")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let notesURL = tempDir.appendingPathComponent("notes.txt")
        let shotURL = tempDir.appendingPathComponent("shot.png")
        try "hello shelf".write(to: notesURL, atomically: true, encoding: .utf8)
        let cgImg = makeTestCGImage(leftWhite: true)
        let pngData = try XCTUnwrap(NSBitmapImageRep(cgImage: cgImg).representation(using: .png, properties: [:]))
        try pngData.write(to: shotURL)

        let store = NotchShelfStore(storageURL: storageURL, managedCopiesDirectory: managedDir)
        XCTAssertEqual(store.addFiles([notesURL, shotURL]), 2)
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.first?.name, "shot.png")

        // Re-adding notes.txt deduplicates and bumps it to the top
        XCTAssertEqual(store.addFiles([notesURL]), 1)
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.first?.name, "notes.txt")

        // Verify 0600 POSIX permissions
        let attrs = try FileManager.default.attributesOfItem(atPath: storageURL.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // Reload in a fresh instance
        let reloaded = NotchShelfStore(storageURL: storageURL, managedCopiesDirectory: managedDir)
        XCTAssertEqual(reloaded.items.count, 2)
        XCTAssertEqual(reloaded.items.first?.name, "notes.txt")

        // Managed image copy is deleted from disk when removed
        let image = try XCTUnwrap(NSImage(data: pngData))
        let parkedImg = try XCTUnwrap(reloaded.addImage(image, name: "clip.png"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: parkedImg.fileURL.path))
        reloaded.remove(id: parkedImg.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: parkedImg.fileURL.path))

        // Removing external file reference NEVER deletes the external file
        let notesItem = try XCTUnwrap(reloaded.items.first(where: { $0.name == "notes.txt" }))
        reloaded.remove(id: notesItem.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: notesURL.path))

        // Pruning drops missing external files
        try FileManager.default.removeItem(at: shotURL)
        reloaded.pruneMissingFiles()
        XCTAssertTrue(reloaded.items.isEmpty)
    }

    @MainActor
    func testClipboardHistoryPrivacyFilterDeduplicationAndCap() {
        let redacted = ["com.1password.1password", "com.apple.Passwords"]

        // Privacy filter blocks concealed, transient, auto-generated & password-manager bundle IDs
        XCTAssertTrue(ClipboardHistoryService.shouldIgnorePasteboard(
            types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"],
            frontmostBundleID: "com.apple.Safari",
            redactedBundleIDs: redacted
        ))
        XCTAssertTrue(ClipboardHistoryService.shouldIgnorePasteboard(
            types: ["org.nspasteboard.TransientType"],
            frontmostBundleID: "com.apple.Safari",
            redactedBundleIDs: redacted
        ))
        XCTAssertTrue(ClipboardHistoryService.shouldIgnorePasteboard(
            types: ["org.nspasteboard.AutoGeneratedType"],
            frontmostBundleID: "com.apple.Safari",
            redactedBundleIDs: redacted
        ))
        XCTAssertTrue(ClipboardHistoryService.shouldIgnorePasteboard(
            types: ["public.utf8-plain-text"],
            frontmostBundleID: "com.1password.1password",
            redactedBundleIDs: redacted
        ))
        XCTAssertFalse(ClipboardHistoryService.shouldIgnorePasteboard(
            types: ["public.utf8-plain-text"],
            frontmostBundleID: "com.apple.Safari",
            redactedBundleIDs: redacted
        ))

        let service = ClipboardHistoryService()
        XCTAssertFalse(service.recordIfAllowed(
            text: "super-secret-password",
            imageJPEGData: nil,
            types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"],
            sourceAppName: "1Password",
            sourceBundleID: "com.1password.1password",
            redactedBundleIDs: redacted
        ))
        XCTAssertTrue(service.entries.isEmpty)

        // Normal entries + deduplication
        XCTAssertTrue(service.recordIfAllowed(
            text: "first", imageJPEGData: nil, types: ["public.utf8-plain-text"],
            sourceAppName: "Safari", sourceBundleID: "com.apple.Safari", redactedBundleIDs: redacted
        ))
        XCTAssertTrue(service.recordIfAllowed(
            text: "second", imageJPEGData: nil, types: ["public.utf8-plain-text"],
            sourceAppName: "Safari", sourceBundleID: "com.apple.Safari", redactedBundleIDs: redacted
        ))
        XCTAssertTrue(service.recordIfAllowed(
            text: "first", imageJPEGData: nil, types: ["public.utf8-plain-text"],
            sourceAppName: "Safari", sourceBundleID: "com.apple.Safari", redactedBundleIDs: redacted
        ))
        XCTAssertEqual(service.entries.count, 2)
        XCTAssertEqual(service.entries.first?.text, "first")

        // Image entry accepted
        XCTAssertTrue(service.recordIfAllowed(
            text: nil, imageJPEGData: Data([0xFF, 0xD8, 0xFF, 0xD9]), types: ["public.png"],
            sourceAppName: "Preview", sourceBundleID: "com.apple.Preview", redactedBundleIDs: redacted
        ))
        XCTAssertEqual(service.entries.first?.kind, .image)

        // Strictly capped at maxEntries (20)
        for i in 0..<25 {
            service.recordIfAllowed(
                text: "clip-\(i)", imageJPEGData: nil, types: ["public.utf8-plain-text"],
                sourceAppName: "Notes", sourceBundleID: "com.apple.Notes", redactedBundleIDs: redacted
            )
        }
        XCTAssertEqual(service.entries.count, ClipboardHistoryService.maxEntries)
        XCTAssertEqual(service.entries.first?.text, "clip-24")

        // NotchTab includes .tray and adaptive height matches 316
        XCTAssertTrue(NotchTab.allCases.contains(.tray))
        XCTAssertEqual(
            KiteHUDView.adaptiveChatHeight(messages: [], hasInlineControlCards: false, selectedTab: .tray),
            316
        )
    }

    @MainActor
    func testMultiThreadChatHistoryMigrationSwitchingSearchAndDelete() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-threads-unit-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // 1. Write legacy v1 single-thread payload
        let legacyJSON = """
        {
          "version": 1,
          "messages": [
            { "role": "user", "text": "Explain Swift concurrency actors" },
            { "role": "assistant", "text": "Actors isolate mutable state safely." }
          ]
        }
        """.data(using: .utf8)!
        try legacyJSON.write(to: tempURL)

        let store = ChatHistoryStore(storageURL: tempURL)
        let migrated = store.loadThreads()
        XCTAssertEqual(migrated.threads.count, 1)
        XCTAssertEqual(migrated.threads[0].title, "Explain Swift concurrency actors")
        XCTAssertEqual(migrated.threads[0].messages.count, 2)

        // 2. Coordinator loads migrated thread and creates a second thread cleanly
        let coord = KiteCoordinator(chatHistoryStore: store)
        let firstThreadID = try XCTUnwrap(coord.activeChatThreadID)
        XCTAssertEqual(coord.chatThreads.count, 1)

        coord.startNewChat()
        XCTAssertNil(coord.activeChatThreadID)
        XCTAssertTrue(coord.chatMessages.isEmpty)
        XCTAssertEqual(coord.chatThreads.count, 1)

        let secondThread = KiteChatThread(
            title: "Plan weekend trip to Tokyo",
            messages: [
                KiteChatMessage(role: .user, text: "Suggest 3 spots in Shibuya"),
                KiteChatMessage(role: .assistant, text: "Try Shibuya Sky, Meiji Shrine, and Nonbei Yokocho.")
            ]
        )
        coord.chatThreads.insert(secondThread, at: 0)
        store.saveThreads(coord.chatThreads, activeThreadID: secondThread.id)

        // 3. Reload verifies multi-thread persistence
        let reloaded = ChatHistoryStore(storageURL: tempURL).loadThreads()
        XCTAssertEqual(reloaded.threads.count, 2)
        XCTAssertEqual(reloaded.activeThreadID, secondThread.id)

        // 4. Search matches by title and message content
        XCTAssertEqual(coord.filteredChatThreads(query: "Shibuya").map(\.id), [secondThread.id])
        XCTAssertEqual(coord.filteredChatThreads(query: "isolate mutable").map(\.id), [firstThreadID])
        XCTAssertEqual(coord.filteredChatThreads(query: "nonexistent-xyz").count, 0)

        // 5. Switch & delete
        coord.selectChatThread(id: firstThreadID)
        XCTAssertEqual(coord.activeChatThreadID, firstThreadID)
        XCTAssertEqual(coord.chatMessages.first?.text, "Explain Swift concurrency actors")

        coord.deleteChatThread(id: firstThreadID)
        XCTAssertEqual(coord.chatThreads.count, 1)
        XCTAssertEqual(coord.activeChatThreadID, secondThread.id)
    }

    @MainActor
    func testCustomHotkeyBindingsFormattingAndAppModeRuleMatching() {
        XCTAssertEqual(HotkeyBinding.defaultSummon.displayString, "⌥Space")
        XCTAssertEqual(HotkeyBinding.defaultAbort.displayString, "⌥Esc")
        XCTAssertEqual(HotkeyBinding.defaultDictate.displayString, "⌥D")
        XCTAssertEqual(HotkeyBinding.defaultRegionSelect.displayString, "⌥S")

        // kVK_ANSI_K = 40, shiftKey = 512, cmdKey = 256
        let custom = HotkeyBinding(keyCode: 40, modifiers: 512 | 256)
        XCTAssertTrue(custom.isValid)
        XCTAssertEqual(custom.displayString, "⇧⌘K")

        let invalid = HotkeyBinding(keyCode: 40, modifiers: 0)
        XCTAssertFalse(invalid.isValid)

        // App-specific auto-mode rules
        let xcodeRule = AppModeRule(
            appMatch: "Xcode",
            preferredMode: .guide,
            customInstructions: "Focus on Swift compiler errors and concise fixes.",
            isEnabled: true
        )
        let disabledMailRule = AppModeRule(
            appMatch: "com.apple.mail",
            preferredMode: .computerUse,
            customInstructions: "",
            isEnabled: false
        )

        XCTAssertTrue(xcodeRule.matches(appName: "Xcode", bundleID: "com.apple.dt.Xcode"))
        XCTAssertTrue(xcodeRule.matches(appName: "Editor", bundleID: "com.apple.dt.Xcode"))
        XCTAssertFalse(disabledMailRule.matches(appName: "Mail", bundleID: "com.apple.mail"))

        let coord = KiteCoordinator()
        coord.settings.appModeRules = [xcodeRule, disabledMailRule]
        coord.mode = .auto

        coord.applyAppModeRuleIfMatched(appName: "Xcode", bundleID: "com.apple.dt.Xcode")
        XCTAssertEqual(coord.mode, .guide)
        XCTAssertEqual(coord.activeAppRuleName, "Xcode")

        coord.applyAppModeRuleIfMatched(appName: "Mail", bundleID: "com.apple.mail")
        XCTAssertNil(coord.activeAppRuleName)
    }

    func testVisionOCRExtractsRenderedTextFromImage() async throws {
        let size = NSSize(width: 460, height: 120)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 44),
            .foregroundColor: NSColor.black
        ]
        ("KITE OCR 2027" as NSString).draw(at: NSPoint(x: 28, y: 34), withAttributes: attrs)
        image.unlockFocus()

        var proposed = CGRect(origin: .zero, size: size)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: &proposed, context: nil, hints: nil))
        let recognized = try await VisionOCRService.extractText(from: cgImage)
        XCTAssertTrue(recognized.uppercased().contains("KITE"), "Expected 'KITE' in OCR output: \(recognized)")
        XCTAssertTrue(recognized.contains("2027"), "Expected '2027' in OCR output: \(recognized)")
    }

    @MainActor
    func testClipboardPinnedClipsPersistSearchAndSurviveEviction() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-pinned-clips-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let service = ClipboardHistoryService(pinnedStorageURL: tempURL)
        service.recordIfAllowed(
            text: "My shipping address",
            imageJPEGData: nil,
            types: ["public.utf8-plain-text"],
            sourceAppName: "Notes",
            sourceBundleID: "com.apple.Notes",
            redactedBundleIDs: []
        )
        service.recordIfAllowed(
            text: "Temporary note",
            imageJPEGData: nil,
            types: ["public.utf8-plain-text"],
            sourceAppName: "Safari",
            sourceBundleID: "com.apple.Safari",
            redactedBundleIDs: []
        )

        let shippingID = try XCTUnwrap(service.entries.first(where: { $0.text == "My shipping address" })?.id)
        service.togglePin(id: shippingID)
        XCTAssertTrue(service.entries.first?.isPinned == true)
        XCTAssertEqual(service.entries.first?.text, "My shipping address")

        // Verify owner-only 0600 permissions
        let attrs = try FileManager.default.attributesOfItem(atPath: tempURL.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // Push 25 unpinned clips — pinned clip must stay at index 0 and never be evicted
        for i in 0..<25 {
            service.recordIfAllowed(
                text: "temp-\(i)",
                imageJPEGData: nil,
                types: ["public.utf8-plain-text"],
                sourceAppName: "Notes",
                sourceBundleID: "com.apple.Notes",
                redactedBundleIDs: []
            )
        }
        XCTAssertEqual(service.entries.first?.id, shippingID)
        XCTAssertEqual(service.entries.filter { !$0.isPinned }.count, ClipboardHistoryService.maxEntries)

        // Search finds pinned clip
        XCTAssertEqual(service.filteredEntries(query: "shipping").map(\.id), [shippingID])

        // clearUnpinned preserves pinned clip
        service.clearUnpinned()
        XCTAssertEqual(service.entries.count, 1)
        XCTAssertEqual(service.entries.first?.id, shippingID)

        // Fresh instance loads ONLY pinned clips
        let reloaded = ClipboardHistoryService(pinnedStorageURL: tempURL)
        XCTAssertEqual(reloaded.entries.count, 1)
        XCTAssertEqual(reloaded.entries.first?.text, "My shipping address")
        XCTAssertTrue(reloaded.entries.first?.isPinned == true)
    }

    @MainActor
    func testFocusTimerCountdownPauseResetAndLiveNotchActivity() {
        let coord = KiteCoordinator()
        let timer = coord.focusTimer
        var completedLabel: String?
        timer.onTimerCompleted = { label in
            completedLabel = label
        }

        XCTAssertFalse(timer.isActive)
        XCTAssertNil(coord.activeNotchLiveActivity)

        timer.start(minutes: 1, label: "Deep Work")
        XCTAssertTrue(timer.isActive)
        XCTAssertEqual(timer.formattedRemaining, "01:00")
        XCTAssertEqual(coord.activeNotchLiveActivity, .timer(remaining: "01:00", label: "Deep Work"))

        timer.tick()
        XCTAssertEqual(timer.formattedRemaining, "00:59")
        XCTAssertEqual(coord.activeNotchLiveActivity, .timer(remaining: "00:59", label: "Deep Work"))

        timer.togglePauseResume()
        XCTAssertFalse(timer.isActive)
        XCTAssertTrue(timer.isPaused)
        XCTAssertNil(coord.activeNotchLiveActivity)

        timer.togglePauseResume()
        XCTAssertTrue(timer.isActive)
        for _ in 0..<59 {
            timer.tick()
        }
        XCTAssertEqual(timer.remainingSeconds, 0)
        XCTAssertFalse(timer.isRunning)
        XCTAssertEqual(completedLabel, "Deep Work")

        timer.start(minutes: 5, label: "Break")
        timer.reset()
        XCTAssertEqual(timer.remainingSeconds, 0)
        XCTAssertFalse(timer.isRunning)
        XCTAssertNil(coord.activeNotchLiveActivity)
    }

    func testUpNextCalendarMeetingURLExtractionAndRelativeTime() {
        let meet = UpNextCalendarService.extractMeetingURL(from: "Sync call: https://meet.google.com/abc-defg-hij tomorrow")
        XCTAssertEqual(meet?.absoluteString, "https://meet.google.com/abc-defg-hij")

        let zoom = UpNextCalendarService.extractMeetingURL(from: "Join Zoom https://us02web.zoom.us/j/123456789?pwd=xyz")
        XCTAssertEqual(zoom?.host, "us02web.zoom.us")

        let teams = UpNextCalendarService.extractMeetingURL(from: "https://teams.microsoft.com/l/meetup-join/19%3ameeting")
        XCTAssertEqual(teams?.host, "teams.microsoft.com")

        XCTAssertNil(UpNextCalendarService.extractMeetingURL(from: "Check docs at https://example.com/agenda"))
        XCTAssertNil(UpNextCalendarService.extractMeetingURL(from: nil))

        let now = Date()
        let activeEvent = UpcomingEventSnapshot(
            id: "1",
            title: "Design Review",
            startDate: now.addingTimeInterval(-120),
            endDate: now.addingTimeInterval(1680),
            calendarName: "Work",
            joinURL: meet
        )
        XCTAssertEqual(activeEvent.relativeStartText(now: now), "Now")

        let soonEvent = UpcomingEventSnapshot(
            id: "2",
            title: "Standup",
            startDate: now.addingTimeInterval(900),
            endDate: now.addingTimeInterval(2700),
            calendarName: "Work",
            joinURL: nil
        )
        XCTAssertEqual(soonEvent.relativeStartText(now: now), "In 15m")
    }

    func testInstantCommandEngineMathConversionsAndSlashCommands() {
        // Math
        XCTAssertEqual(InstantCommandEngine.evaluate("245 * 1.0825"), .math(expression: "245 * 1.0825", formatted: "265.2125"))
        XCTAssertEqual(InstantCommandEngine.evaluate("(10 + 5) * 3"), .math(expression: "(10 + 5) * 3", formatted: "45"))
        XCTAssertEqual(InstantCommandEngine.evaluate("15% of 240"), .math(expression: "15% of 240", formatted: "36"))
        XCTAssertEqual(InstantCommandEngine.evaluate("2^10"), .math(expression: "2^10", formatted: "1024"))
        XCTAssertNil(InstantCommandEngine.evaluate("42"))
        XCTAssertNil(InstantCommandEngine.evaluate("2027-01-01"))

        // Unit conversions
        XCTAssertEqual(InstantCommandEngine.evaluate("72F to C"), .unitConversion(input: "72F to C", formatted: "22.22 °C"))
        XCTAssertEqual(InstantCommandEngine.evaluate("1024 MB to GB"), .unitConversion(input: "1024 MB to GB", formatted: "1 GB"))
        if case .unitConversion(_, let formatted)? = InstantCommandEngine.evaluate("10 km to mi") {
            XCTAssertTrue(formatted.hasPrefix("6.213") && formatted.hasSuffix("mi"), "Got: \(formatted)")
        } else {
            XCTFail("Expected km to mi conversion")
        }

        // Slash commands
        XCTAssertEqual(InstantCommandEngine.evaluate("/timer 15m Deep Work"), .timer(minutes: 15, label: "Deep Work"))
        XCTAssertEqual(InstantCommandEngine.evaluate("/open Safari"), .openApp(name: "Safari"))
        XCTAssertEqual(InstantCommandEngine.evaluate("/snap"), .builtInSlash(.snap))
        XCTAssertEqual(InstantCommandEngine.evaluate("/ocr"), .builtInSlash(.ocr))

        let suggestions = InstantCommandEngine.slashSuggestions(for: "/t", workflows: [])
        XCTAssertTrue(suggestions.contains(where: { $0.trigger == "/timer" }))
        XCTAssertTrue(InstantCommandEngine.slashSuggestions(for: "/timer 15", workflows: []).isEmpty)
    }

    func testGeminiUsageMetadataParsingFromSSEAndResponse() {
        let sseWithUsage = #"data: {"candidates":[{"content":{"parts":[{"text":"Done!"}]}}],"usageMetadata":{"promptTokenCount":120,"candidatesTokenCount":35,"totalTokenCount":155}}"#
        let parsed = GeminiComputerUseAgent.parseSSEDataLine(sseWithUsage)
        XCTAssertEqual(parsed?.text, "Done!")
        XCTAssertEqual(parsed?.usage, GeminiUsageMetadata(promptTokens: 120, outputTokens: 35, totalTokens: 155))

        // Trailing usage-only chunk with no candidates
        let usageOnlySSE = #"data: {"usageMetadata":{"promptTokenCount":200,"candidatesTokenCount":45,"totalTokenCount":245}}"#
        let usageOnly = GeminiComputerUseAgent.parseSSEDataLine(usageOnlySSE)
        XCTAssertEqual(usageOnly?.text, "")
        XCTAssertEqual(usageOnly?.usage, GeminiUsageMetadata(promptTokens: 200, outputTokens: 45, totalTokens: 245))
    }

    @MainActor
    func testCoordinatorSessionTokenTrackingAndReset() {
        let coord = KiteCoordinator()
        XCTAssertEqual(coord.sessionRequestCount, 0)
        XCTAssertEqual(coord.sessionTotalTokens, 0)

        coord.recordTurnUsage(GeminiUsageMetadata(promptTokens: 100, outputTokens: 25, totalTokens: 125), latencyMs: 640)
        coord.recordTurnUsage(GeminiUsageMetadata(promptTokens: 80, outputTokens: 40, totalTokens: 120), latencyMs: 420)
        XCTAssertEqual(coord.sessionRequestCount, 2)
        XCTAssertEqual(coord.sessionPromptTokens, 180)
        XCTAssertEqual(coord.sessionOutputTokens, 65)
        XCTAssertEqual(coord.sessionTotalTokens, 245)
        XCTAssertEqual(coord.lastResponseLatencyMs, 420)

        coord.resetSessionUsage()
        XCTAssertEqual(coord.sessionRequestCount, 0)
        XCTAssertEqual(coord.sessionTotalTokens, 0)
        XCTAssertEqual(coord.lastResponseLatencyMs, 0)
    }

    func testMarkdownTableParsingAndSyntaxHighlighting() {
        let md = """
        Summary:
        | Feature | Status |
        | --- | --- |
        | OCR | Ready |
        | Tables | Ready |
        """
        let blocks = MarkdownMessageParser.parse(md)
        XCTAssertEqual(blocks, [
            .paragraph(id: 0, text: "Summary:"),
            .table(
                id: 1,
                headers: ["Feature", "Status"],
                rows: [
                    ["OCR", "Ready"],
                    ["Tables", "Ready"]
                ]
            )
        ])

        let sample = "let x = 42 // note\nlet s = \"hi\""
        let highlighted = MarkdownSyntaxHighlighter.highlight(code: sample, language: "swift")
        XCTAssertEqual(String(highlighted.characters), sample)
        XCTAssertGreaterThan(Array(highlighted.runs).count, 3)
    }

    func testMediaNowPlayingExtendedMetadataParsingAndProgress() {
        let extended = MediaNowPlayingService.parseDelimitedPlayerOutput(
            "playing|||Midnight City|||M83|||Hurry Up|||105|||210000|||https://i.scdn.co/image/abc123",
            appName: "Spotify"
        )
        XCTAssertEqual(extended?.title, "Midnight City")
        XCTAssertEqual(extended?.positionSeconds ?? 0, 105.0, accuracy: 0.1)
        XCTAssertEqual(extended?.durationSeconds ?? 0, 210.0, accuracy: 0.1)
        XCTAssertEqual(extended?.progress ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(extended?.formattedPosition, "1:45")
        XCTAssertEqual(extended?.formattedDuration, "3:30")
        XCTAssertEqual(extended?.artworkURL?.absoluteString, "https://i.scdn.co/image/abc123")

        // Legacy 4-field format remains supported
        let legacy = MediaNowPlayingService.parseDelimitedPlayerOutput(
            "paused|||Starboy|||The Weeknd|||Starboy",
            appName: "Music"
        )
        XCTAssertEqual(legacy?.title, "Starboy")
        XCTAssertEqual(legacy?.durationSeconds, 0)
        XCTAssertNil(legacy?.artworkURL)
    }

    func testChatMessageAttachmentThumbnailsRoundTripCodable() throws {
        let thumb = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let msg = KiteChatMessage(
            role: .user,
            text: "What is this?",
            attachmentNames: ["shot.png"],
            attachmentThumbnails: [thumb]
        )
        let encoded = try JSONEncoder().encode(msg)
        let decoded = try JSONDecoder().decode(KiteChatMessage.self, from: encoded)
        XCTAssertEqual(decoded.attachmentThumbnails, [thumb])

        // Legacy JSON without attachmentThumbnails decodes cleanly
        let legacyJSON = #"{"role":"user","text":"hello"}"#.data(using: .utf8)!
        let legacyDecoded = try JSONDecoder().decode(KiteChatMessage.self, from: legacyJSON)
        XCTAssertTrue(legacyDecoded.attachmentThumbnails.isEmpty)
    }
}
