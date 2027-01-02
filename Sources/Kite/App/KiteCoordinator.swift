import Foundation
import AppKit
import SwiftUI
import os

private let coordLogger = Logger(subsystem: "com.kiteapp.mac", category: "Coordinator")

public struct TrailSample: Identifiable, Equatable {
    public let id = UUID()
    public let point: NormalizedPoint
    public let createdAt: Date
}

public enum KiteQuickAction: String, CaseIterable, Identifiable {
    case whatsHere = "What's Here?"
    case explainThis = "Explain This"
    case spotIssue = "Spot Issue"
    case summarize = "Summarize"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .whatsHere: return "scope"
        case .explainThis: return "sparkles"
        case .spotIssue: return "exclamationmark.bubble"
        case .summarize: return "text.alignleft"
        }
    }

    public var prompt: String {
        switch self {
        case .whatsHere:
            return "Look at the single specific element or area right at my cursor position. Highlight just that one area and briefly describe what it is and what's going on."
        case .explainThis:
            return "Explain the single specific thing at my cursor (or selection) clearly and concisely, highlighting only that one area."
        case .spotIssue:
            return "Check the area around my cursor for any error, warning, or issue. Highlight just that one spot if found and explain what's wrong."
        case .summarize:
            return "Summarize the main content in the section I'm looking at concisely."
        }
    }
}

/// Central `@MainActor` orchestrator connecting the animated Gemini Sparkle overlay,
/// floating Kite HUD, Gemini Live API, Gemini Computer Use loop, ScreenCaptureKit, and CGEvent executor.
@MainActor
public final class KiteCoordinator: ObservableObject {
    // MARK: - Published UI State

    @Published public var isStarVisible: Bool = true
    @Published public var isSummoned: Bool = false
    @Published public var notchPresentation: NotchPresentation = .hidden
    @Published public var mode: KiteMode = .auto
    @Published public var state: CompanionState = .dormant
    @Published public var promptText: String = ""
    @Published public var settings: AppSettings {
        didSet { persistSettings() }
    }

    // Non-published cursor coordinates so moving the mouse NEVER triggers SwiftUI objectWillChange storms!
    public var companionPosition: NormalizedPoint = NormalizedPoint(x: 860, y: 90)
    public var pinnedCursorPoint: NormalizedPoint?
    @Published public var trail: [TrailSample] = []
    @Published public var annotations: [OverlayAnnotation] = [] {
        didSet { syncAnnotationCleanupTimer() }
    }
    @Published public var inputAudioLevel: Double = 0
    @Published public var outputAudioLevel: Double = 0
    @Published public var isLiveSessionActive: Bool = false
    @Published public var isLiveMicMuted: Bool = false
    @Published public var isDictating: Bool = false
    @Published public var isLiveScreenShareEnabled: Bool = true
    @Published public var lastAssistantMessage: String = ""
    @Published public var cursorBubbleText: String = ""
    @Published public var liveInputCaption: String = ""
    @Published public var activeTargetAppName: String = ""
    @Published public var activeTargetBundleID: String = ""
    @Published public var activeAppRuleName: String? = nil
    @Published public var isSelectingRegion: Bool = false
    @Published public var selectedRegion: NormalizedRect?
    @Published public var isSpeakingReply: Bool = false
    @Published public var activityLog: [ActivityEntry] = []
    @Published public var pendingConfirmation: ActionConfirmation?

    // Milestone 5: Multi-Step Automation Controls & Interactive Visual Walkthroughs
    @Published public var isAutomationRunning: Bool = false
    @Published public var isAutomationPaused: Bool = false
    @Published public var activeAutomationStep: Int = 0
    @Published public var automationStepSummary: String = ""
    @Published public var activeWalkthroughSteps: [WalkthroughStep] = []
    @Published public var currentWalkthroughIndex: Int = 0

    // HeyClicky-Style Guided Hover Tour State
    @Published public var isGuidedTourActive: Bool = false
    @Published public var guidedTourIndex: Int = 0
    @Published public var guidedTourTotal: Int = 0
    @Published public var guidedTourCurrentTitle: String = ""

    // Contextual Multi-Turn Notch Chat & Native Notch Tabs
    @Published public var chatThreads: [KiteChatThread] = []
    @Published public var activeChatThreadID: UUID? = nil
    @Published public var chatMessages: [KiteChatMessage] = []
    @Published public var pendingAttachments: [NotchAttachment] = []
    @Published public var isChatExpanded: Bool = true
    @Published public var isNotchPinned: Bool = false
    @Published public var selectedNotchTab: NotchTab = .chat
    @Published public var activeHighlightedSlideID: UUID?

    // Milestone 6: In-App GitHub Release Update Checker
    @Published public var updateStatus: UpdateCheckStatus = .idle

    // Session Gemini Token & Latency Visibility (BYO-Key)
    @Published public var sessionPromptTokens: Int = 0
    @Published public var sessionOutputTokens: Int = 0
    @Published public var sessionRequestCount: Int = 0
    @Published public var lastResponseLatencyMs: Int = 0

    public var sessionTotalTokens: Int {
        sessionPromptTokens + sessionOutputTokens
    }

    public func recordTurnUsage(_ usage: GeminiUsageMetadata?, latencyMs: Int) {
        sessionRequestCount += 1
        lastResponseLatencyMs = max(0, latencyMs)
        if let usage {
            sessionPromptTokens += usage.promptTokens
            sessionOutputTokens += usage.outputTokens
        }
    }

    public func resetSessionUsage() {
        sessionPromptTokens = 0
        sessionOutputTokens = 0
        sessionRequestCount = 0
        lastResponseLatencyMs = 0
    }

    // Permissions status (refreshed on open / demand)
    @Published public var hasScreenPermission: Bool = false
    @Published public var hasAccessibilityPermission: Bool = false
    @Published public var hasMicrophonePermission: Bool = false
    @Published public var hasSpeechPermission: Bool = false

    /// Provided by OverlayWindowController so moving the cursor over our own HUD pill
    /// preserves `pinnedCursorPoint` on the underlying app element the user was pointing at!
    public var hudScreenRectProvider: (() -> CGRect?)?

    /// Hardware-accelerated zero-redraw callback that moves `OverlayWindowController.starWindow` directly.
    public var onStarScreenPointChanged: ((NSPoint) -> Void)?

    public var shouldShowCursorBubble: Bool {
        guard settings.showCursorSpeechBubble else { return false }
        if !cursorBubbleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if isDictating { return true }
        switch state {
        case .thinking, .acting, .confirming, .listening, .guiding:
            return true
        default:
            return false
        }
    }

    public var shouldShowEdgeAura: Bool {
        guard isSummoned else { return false }
        if isDictating { return true }
        switch state {
        case .listening, .thinking, .acting:
            return true
        default:
            return false
        }
    }

    public var isAutopilotActive: Bool {
        if isAutopilotGliding || isReturningToCursor || isStarAnchoredToTarget || isGuidedTourActive { return true }
        if case .acting = state { return true }
        return false
    }

    public var activeNotchLiveActivity: NotchLiveActivity? {
        guard settings.enableLiveNotchActivity,
              notchPresentation == .hidden,
              !isSelectingRegion else {
            return nil
        }
        if isDictating || state == .listening || isLiveSessionActive {
            return .listening
        }
        if case .acting(let intent) = state {
            return .acting(step: max(1, activeAutomationStep), intent: intent)
        }
        if isGuidedTourActive {
            return .tour(
                index: guidedTourIndex + 1,
                total: max(1, guidedTourTotal),
                title: guidedTourCurrentTitle
            )
        }
        if case .thinking(let detail) = state {
            return .thinking(detail)
        }
        if isSpeakingReply {
            return .speaking
        }
        if focusTimer.isActive {
            return .timer(remaining: focusTimer.formattedRemaining, label: focusTimer.label)
        }
        if let track = mediaService.snapshot, track.isPlaying {
            return .playing(title: track.title, artist: track.artist)
        }
        return nil
    }

    // MARK: - Services

    public let authManager = GoogleAuthManager()
    public let memoryStore = MemoryAndWorkflowStore()
    public let chatHistoryStore: ChatHistoryStore
    public let shelfStore: NotchShelfStore
    public let clipboardService: ClipboardHistoryService
    public let updateChecker = ReleaseUpdateChecker()
    public let mediaService = MediaNowPlayingService()
    public let focusTimer = FocusTimerService()
    public let calendarService = UpNextCalendarService()
    public let screenService = ScreenContextService()
    public let inputExecutor = DesktopInputExecutor()
    public let audioEngine = LiveAudioEngine()
    public let liveClient: GeminiLiveClient
    public let computerUseAgent: GeminiComputerUseAgent
    private let talkBackEngine = SpeechTalkBackEngine()
    private let dictationEngine = DictationEngine()

    private var activeTask: Task<Void, Never>?
    private var guidedTourTask: Task<Void, Never>?
    private var returnGlideTask: Task<Void, Never>?
    private var guidedTourSkipContinuation: CheckedContinuation<Void, Never>?
    private var hudAutoHideTask: Task<Void, Never>?
    private var bubbleAutoHideTask: Task<Void, Never>?
    private var notchHoverEnterTask: Task<Void, Never>?
    private var notchHoverLeaveTask: Task<Void, Never>?
    private var notchOpenedAt: Date = .distantPast
    private var isCursorInNotchZone: Bool = false
    private var isHUDHovered: Bool = false
    private var confirmationContinuation: CheckedContinuation<Bool, Never>?
    private var pauseContinuation: CheckedContinuation<Void, Never>?
    private var stepOnceRequested: Bool = false
    private var activeWalkthroughDisplayBounds: CGRect?
    private var lastCaptureDisplayBounds: CGRect?
    private var activeAssistantMessageID: UUID?
    private var trailCleanupTimer: Timer?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalClickMonitor: Any?
    private var isAutopilotGliding: Bool = false
    private var isReturningToCursor: Bool = false
    private var isStarAnchoredToTarget: Bool = false
    private var anchorHoldUntil: Date = .distantPast
    private var anchorStartMouseLocation: NSPoint?
    private var currentStarScreenPointCache: NSPoint = NSEvent.mouseLocation
    private var workspaceObserver: NSObjectProtocol?
    private var lastExternalApp: NSRunningApplication?
    private var guideHistory: [String] = []
    private var lastPromptGoal: String = ""
    private let settingsKey = "com.kiteapp.settings.v1"

    private static var isRunningTests: Bool {
        NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    public init(
        chatHistoryStore: ChatHistoryStore? = nil,
        shelfStore: NotchShelfStore? = nil,
        clipboardService: ClipboardHistoryService? = nil
    ) {
        let isRunningTests = Self.isRunningTests
        if let chatHistoryStore {
            self.chatHistoryStore = chatHistoryStore
        } else if isRunningTests {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("kite-test-chat-\(UUID().uuidString).json")
            self.chatHistoryStore = ChatHistoryStore(storageURL: tempURL)
        } else {
            self.chatHistoryStore = ChatHistoryStore()
        }

        if let shelfStore {
            self.shelfStore = shelfStore
        } else if isRunningTests {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("kite-test-shelf-\(UUID().uuidString)", isDirectory: true)
            self.shelfStore = NotchShelfStore(
                storageURL: tempDir.appendingPathComponent("file_shelf.json"),
                managedCopiesDirectory: tempDir.appendingPathComponent("ShelfFiles", isDirectory: true)
            )
        } else {
            self.shelfStore = NotchShelfStore()
        }

        self.clipboardService = clipboardService ?? ClipboardHistoryService()

        let loadedSettings: AppSettings
        if let data = UserDefaults.standard.data(forKey: "com.kiteapp.settings.v1"),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            loadedSettings = decoded
        } else {
            loadedSettings = AppSettings()
        }
        self.settings = loadedSettings
        self.mode = loadedSettings.defaultMode
        self.liveClient = GeminiLiveClient(authManager: authManager)
        self.computerUseAgent = GeminiComputerUseAgent(authManager: authManager)
        let loadedChat = self.chatHistoryStore.loadThreads()
        self.chatThreads = loadedChat.threads
        self.activeChatThreadID = loadedChat.activeThreadID
        if let activeID = loadedChat.activeThreadID,
           let activeThread = loadedChat.threads.first(where: { $0.id == activeID }) {
            self.chatMessages = activeThread.messages
        } else {
            self.chatMessages = loadedChat.threads.first?.messages ?? []
        }

        talkBackEngine.onSpeakingChanged = { [weak self] speaking in
            self?.isSpeakingReply = speaking
        }

        focusTimer.onTimerCompleted = { [weak self] label in
            guard let self else { return }
            if !Self.isRunningTests {
                NSSound(named: "Glass")?.play()
            }
            self.performNotchHaptic(.generic)
            self.cursorBubbleText = "\(label) complete!"
            self.scheduleBubbleAutoHide(for: self.cursorBubbleText, isQuickActionCompletion: true)
        }
        if !Self.isRunningTests {
            calendarService.checkAuthorizationStatus()
        }

        configureDictationCallbacks()
        configureLiveCallbacks()
        observeActiveExternalApp()
        installEventDrivenMouseMonitors()
        refreshPermissions()
        syncClipboardMonitoring()

        if let initialCursor = currentCursorNormalizedPoint() {
            pinnedCursorPoint = initialCursor
            companionPosition = NormalizedPoint(
                x: min(max(initialCursor.x + 19, 28), 972),
                y: min(max(initialCursor.y - 15, 28), 972)
            )
        }
    }

    // MARK: - Summon / Dismiss (Top Notch HUD + Always-On Cursor Star)

    public func toggleSummon() {
        if isSummoned || notchPresentation == .expanded {
            dismiss()
        } else {
            summon()
        }
    }

    public func toggleStarVisibility() {
        isStarVisible.toggle()
        if isStarVisible {
            onStarScreenPointChanged?(currentStarScreenPoint())
        }
    }

    /// Subtle native MacBook Force Touch haptic micro-tap when interacting with the hardware notch.
    public func performNotchHaptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
        guard settings.enableNotchHaptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    public func selectNotchTab(_ tab: NotchTab) {
        guard selectedNotchTab != tab else { return }
        selectedNotchTab = tab
        performNotchHaptic(.alignment)
        noteHUDInteraction()
        if tab == .media {
            mediaService.refresh()
        }
    }

    /// Gently slides the unified iOS Chat window straight down from the top notch on hover.
    public func peekNotch() {
        guard notchPresentation == .hidden, !isSelectingRegion else { return }
        cancelNotchHoverTimers()
        notchOpenedAt = Date()
        notchPresentation = .peeking
        performNotchHaptic(.alignment)
        if selectedNotchTab == .media {
            mediaService.refresh()
        }
    }

    /// Promotes a hover-peeked chat window into full interactive focus when the user clicks or types.
    public func engageNotchChatFromPeek() {
        guard notchPresentation == .peeking else {
            return
        }
        cancelAutoHideTimers()
        cancelNotchHoverTimers()
        isSummoned = true
        isChatExpanded = true
        notchPresentation = .expanded
        if state == .dormant {
            state = .summoned
        }
    }

    /// Retracts the notch smoothly back into the bezel when the cursor leaves,
    /// returning keyboard focus back to the user's previous app if Kite is still frontmost.
    public func retractNotchFromPeek() {
        guard notchPresentation != .hidden, !isNotchPinned else { return }
        guard promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              pendingAttachments.isEmpty else { return }
        cancelNotchHoverTimers()
        isSummoned = false
        notchPresentation = .hidden
        if state == .dormant {
            state = isStarVisible ? .summoned : .dormant
        }
        restoreExternalAppFocusIfKiteFrontmost()
    }

    /// Pins or unpins the notch chat window so it stays open while working across other apps.
    public func toggleNotchPinned() {
        isNotchPinned.toggle()
        performNotchHaptic(.generic)
        if isNotchPinned {
            cancelAutoHideTimers()
            cancelNotchHoverTimers()
            if notchPresentation == .peeking {
                engageNotchChatFromPeek()
            } else if notchPresentation == .hidden {
                summon()
            }
        }
    }

    /// Expands from either `.hidden` or `.peeking` into the full interactive Notch window.
    public func summon() {
        refreshPermissions()
        cancelAutoHideTimers()
        cancelNotchHoverTimers()
        notchOpenedAt = Date()
        isStarVisible = true
        isSummoned = true
        isChatExpanded = true
        notchPresentation = .expanded
        state = .summoned

        // Ensure the Kite Star is positioned right beside the user's cursor immediately
        let landingPoint = currentCursorNormalizedPoint() ?? NormalizedPoint(x: 520, y: 340)
        pinnedCursorPoint = landingPoint
        companionPosition = NormalizedPoint(
            x: min(max(landingPoint.x + 19, 28), 972),
            y: min(max(landingPoint.y - 15, 28), 972)
        )
        onStarScreenPointChanged?(currentStarScreenPoint())
    }

    /// Smoothly retracts the Top-Notch window back into the notch while keeping the Kite Star visible on the cursor!
    public func dismiss() {
        cancelAutoHideTimers()
        cancelNotchHoverTimers()
        stopGuidedTour(returnToCursor: false)
        stopDictation(submit: false)
        talkBackEngine.stop()
        stopAllActivity()
        isSelectingRegion = false
        selectedRegion = nil
        cursorBubbleText = ""
        liveInputCaption = ""
        activeWalkthroughSteps.removeAll()
        currentWalkthroughIndex = 0
        annotations.removeAll()
        trail.removeAll()
        state = isStarVisible ? .summoned : .dormant
        isSummoned = false
        notchPresentation = .hidden
        restoreExternalAppFocusIfKiteFrontmost()
    }

    private func cancelNotchHoverTimers() {
        notchHoverEnterTask?.cancel()
        notchHoverEnterTask = nil
        notchHoverLeaveTask?.cancel()
        notchHoverLeaveTask = nil
    }

    /// Pure geometry test for the top-center notch hot zone (avoids accidental triggers on left/right menu items).
    public static func isPointInNotchHotZone(
        _ point: NSPoint,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        hasPhysicalNotch: Bool
    ) -> Bool {
        let halfWidth: CGFloat = hasPhysicalNotch ? 128 : 115
        guard abs(point.x - screenFrame.midX) <= halfWidth else { return false }
        if hasPhysicalNotch {
            let notchHeight = max(28, screenFrame.maxY - visibleFrame.maxY)
            return point.y >= (screenFrame.maxY - notchHeight - 4) && point.y <= screenFrame.maxY + 2
        } else {
            return point.y >= (screenFrame.maxY - 14) && point.y <= screenFrame.maxY + 2
        }
    }

    public func dismissBubbleAndHighlights() {
        bubbleAutoHideTask?.cancel()
        bubbleAutoHideTask = nil
        stopGuidedTour(returnToCursor: true)
        isStarAnchoredToTarget = false
        cursorBubbleText = ""
        activeWalkthroughSteps.removeAll()
        currentWalkthroughIndex = 0
        annotations.removeAll()
        selectedRegion = nil
        if isSummoned && !isLiveSessionActive && !isDictating {
            state = .summoned
        }
    }

    public func setHUDHovered(_ hovered: Bool) {
        // Hover detection is driven strictly by hardware screen coordinates in handleRawMouseMoved()
        // to eliminate SwiftUI spring-animation .onHover oscillation/flicker.
        isHUDHovered = hovered
    }

    private func schedulePeekRetract() {
        guard settings.autoHideOnHoverLeave, !isNotchPinned else { return }
        guard notchHoverLeaveTask == nil else { return }
        notchHoverLeaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, let self else { return }
            self.notchHoverLeaveTask = nil
            guard self.settings.autoHideOnHoverLeave,
                  self.notchPresentation != .hidden,
                  !self.isNotchPinned,
                  !self.isCursorInNotchZone,
                  !self.isDictating,
                  !self.isLiveSessionActive,
                  !self.isAutomationRunning,
                  !self.isGuidedTourActive,
                  self.pendingConfirmation == nil,
                  self.pendingAttachments.isEmpty,
                  self.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            if case .thinking = self.state { return }
            if case .acting = self.state { return }
            self.retractNotchFromPeek()
        }
    }

    public func noteHUDInteraction() {
        if notchPresentation == .peeking && !promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            engageNotchChatFromPeek()
        }
    }

    /// Auto-hides the floating cursor speech bubble cleanly after a task/response finishes!
    public func scheduleBubbleAutoHide(for text: String, isQuickActionCompletion: Bool = false) {
        bubbleAutoHideTask?.cancel()
        let baseSeconds = max(2.5, settings.bubbleAutoHideSeconds)
        let computedDelay: Double
        if isQuickActionCompletion {
            computedDelay = min(baseSeconds, 3.8)
        } else {
            // Give slightly longer for multi-sentence explanations (~4s..9s)
            let wordCount = text.split(separator: " ").count
            let readingTime = max(baseSeconds, min(10.0, Double(wordCount) * 0.22 + 2.5))
            computedDelay = readingTime
        }

        bubbleAutoHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(computedDelay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            // Don't hide if user started a new task/dictation/live call
            if self.isDictating || self.isLiveSessionActive || self.isSpeakingReply
                || self.isAutomationRunning || self.isGuidedTourActive || !self.activeWalkthroughSteps.isEmpty {
                return
            }
            if case .thinking = self.state { return }
            if case .acting = self.state { return }
            if case .confirming = self.state { return }

            self.cursorBubbleText = ""
            if self.isStarAnchoredToTarget {
                self.smoothReturnStarToCursor(duration: 0.36)
            }
            if case .guiding = self.state {
                self.state = .summoned
            }
            self.scheduleHUDAutoHide()
        }
    }

    /// Kept as a clean hook for post-task completion; timed seconds countdown has been replaced by
    /// `settings.autoHideOnHoverLeave` so the notch tucks away naturally whenever the cursor leaves.
    public func scheduleHUDAutoHide() {
        hudAutoHideTask?.cancel()
        hudAutoHideTask = nil
        if settings.autoHideOnHoverLeave && notchPresentation != .hidden && !isNotchPinned && !isCursorInNotchZone {
            schedulePeekRetract()
        }
    }

    private func cancelAutoHideTimers() {
        hudAutoHideTask?.cancel()
        hudAutoHideTask = nil
        bubbleAutoHideTask?.cancel()
        bubbleAutoHideTask = nil
    }

    public func emergencyStop() {
        stopGuidedTour(returnToCursor: true)
        stopDictation(submit: false)
        talkBackEngine.stop()
        stopAllActivity()
        appendLog(.system, "Stopped by user (Kill Switch).")
        if isSummoned {
            state = .summoned
        }
    }

    public func clearAnnotations() {
        activeWalkthroughSteps.removeAll()
        currentWalkthroughIndex = 0
        annotations.removeAll()
        selectedRegion = nil
        if case .guiding = state {
            state = .summoned
        }
    }

    // MARK: - Milestone 5: Multi-Step Pause / Resume / Step-Through & Visual Walkthroughs

    public func pauseAutomation() {
        guard isAutomationRunning, !isAutomationPaused else { return }
        isAutomationPaused = true
        stepOnceRequested = false
        state = .guiding("Paused at step \(max(1, activeAutomationStep))")
        appendLog(.system, "Automation paused at step \(max(1, activeAutomationStep)).")
    }

    public func resumeAutomation() {
        guard isAutomationRunning else { return }
        isAutomationPaused = false
        stepOnceRequested = false
        let cont = pauseContinuation
        pauseContinuation = nil
        cont?.resume()
        appendLog(.system, "Automation resumed.")
    }

    public func stepAutomationOnce() {
        guard isAutomationRunning, isAutomationPaused else { return }
        stepOnceRequested = true
        isAutomationPaused = false
        let cont = pauseContinuation
        pauseContinuation = nil
        cont?.resume()
        appendLog(.system, "Stepping forward 1 action…")
    }

    private func waitIfAutomationPaused() async {
        guard isAutomationPaused else { return }
        state = .guiding("Paused — click Next Step or Resume")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.pauseContinuation = continuation
        }
    }

    // MARK: - HeyClicky-Style Guided Hover Tour (Star Glides Across Screen Explaining Each Spot)

    public func startGuidedTour(_ stops: [GuidedTourStop], summary: String, displayBounds: CGRect? = nil) {
        guard !stops.isEmpty else { return }
        cancelAutoHideTimers()
        stopGuidedTour(returnToCursor: false)

        isGuidedTourActive = true
        guidedTourTotal = stops.count
        guidedTourIndex = 0
        anchorStarAtTarget(holdSeconds: 3.0)
        if let displayBounds { lastCaptureDisplayBounds = displayBounds }

        let displaySummary = summary.isEmpty ? "Here's what stands out on your screen:" : summary
        lastAssistantMessage = displaySummary
        upsertAssistantChatMessage(text: displaySummary, tourStops: stops)
        appendLog(.gemini, displaySummary)

        guidedTourTask = Task { [weak self] in
            guard let self else { return }
            for (idx, stop) in stops.enumerated() {
                if Task.isCancelled { break }
                self.guidedTourIndex = idx
                self.guidedTourCurrentTitle = stop.title
                self.activeHighlightedSlideID = stop.id

                // Position the star right beside the spot (without covering the content itself)
                let perch: NormalizedPoint
                if let rect = stop.rect {
                    let preferRight = rect.x + rect.width < 760
                    let px = preferRight
                        ? min(rect.x + rect.width + 18, 955)
                        : max(rect.x - 18, 45)
                    let py = min(max(rect.y + min(rect.height * 0.35, 36), 44), 920)
                    perch = NormalizedPoint(x: px, y: py)
                } else {
                    perch = NormalizedPoint(
                        x: min(max(stop.point.x + 18, 42), 950),
                        y: min(max(stop.point.y - 10, 42), 920)
                    )
                }

                // Clear old box while gliding so the transition feels crisp and un-cluttered
                self.annotations.removeAll()
                self.state = .guiding(stop.title)
                await self.glideCompanion(to: perch, duration: 0.42, displayBounds: displayBounds)
                if Task.isCancelled { break }

                if let rect = stop.rect {
                    self.annotations = [OverlayAnnotation(kind: .box, rect: rect, label: stop.title)]
                } else {
                    self.spawnClickRipple(at: stop.point)
                }

                self.cursorBubbleText = stop.callout
                self.appendLog(.action, "Hovering \(stop.title): \(stop.callout)")

                if self.settings.speakResponsesAloud {
                    self.talkBackEngine.speak(stop.callout)
                }

                await self.dwellForTourStop(seconds: stop.dwellSeconds)
            }

            guard !Task.isCancelled else { return }
            // Smoothly wrap up tour and glide the Star right back to the user's cursor!
            self.annotations.removeAll()
            self.cursorBubbleText = ""
            self.isGuidedTourActive = false
            self.guidedTourTotal = 0
            self.guidedTourIndex = 0
            self.guidedTourCurrentTitle = ""
            self.activeHighlightedSlideID = nil

            self.smoothReturnStarToCursor(duration: 0.38)
            self.state = self.isSummoned ? .summoned : (self.isStarVisible ? .summoned : .dormant)
            self.scheduleHUDAutoHide()
        }
    }

    public func skipToNextTourStop() {
        let cont = guidedTourSkipContinuation
        guidedTourSkipContinuation = nil
        cont?.resume()
    }

    public func stopGuidedTour(returnToCursor: Bool = true) {
        guidedTourTask?.cancel()
        guidedTourTask = nil
        let cont = guidedTourSkipContinuation
        guidedTourSkipContinuation = nil
        cont?.resume()

        let wasActive = isGuidedTourActive
        isGuidedTourActive = false
        guidedTourTotal = 0
        guidedTourIndex = 0
        guidedTourCurrentTitle = ""

        if wasActive {
            annotations.removeAll()
            cursorBubbleText = ""
            activeHighlightedSlideID = nil
            if returnToCursor {
                smoothReturnStarToCursor(duration: 0.34)
            } else {
                isStarAnchoredToTarget = false
                anchorStartMouseLocation = nil
                anchorHoldUntil = .distantPast
            }
            if isSummoned {
                state = .summoned
                scheduleHUDAutoHide()
            }
        }
    }

    private func dwellForTourStop(seconds: Double) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
            group.addTask { @MainActor [weak self] in
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    self?.guidedTourSkipContinuation = cont
                }
            }
            _ = await group.next()
            group.cancelAll()
            await MainActor.run { [weak self] in
                let cont = self?.guidedTourSkipContinuation
                self?.guidedTourSkipContinuation = nil
                cont?.resume()
            }
        }
    }

    public func startWalkthrough(_ steps: [WalkthroughStep], summary: String, displayBounds: CGRect? = nil) {
        guard !steps.isEmpty else { return }
        bubbleAutoHideTask?.cancel()
        hudAutoHideTask?.cancel()
        activeWalkthroughSteps = steps
        currentWalkthroughIndex = 0
        activeWalkthroughDisplayBounds = displayBounds
        if !summary.isEmpty {
            lastAssistantMessage = summary
            appendLog(.gemini, summary)
        }
        if let displayBounds { lastCaptureDisplayBounds = displayBounds }
        upsertAssistantChatMessage(
            text: summary.isEmpty ? "Walkthrough ready (\(steps.count) steps)" : summary,
            walkthroughSteps: steps
        )
        presentCurrentWalkthroughStep()
    }

    public func nextWalkthroughStep() {
        guard !activeWalkthroughSteps.isEmpty else { return }
        if currentWalkthroughIndex + 1 < activeWalkthroughSteps.count {
            currentWalkthroughIndex += 1
            presentCurrentWalkthroughStep()
        } else {
            finishWalkthrough()
        }
    }

    public func previousWalkthroughStep() {
        guard !activeWalkthroughSteps.isEmpty, currentWalkthroughIndex > 0 else { return }
        currentWalkthroughIndex -= 1
        presentCurrentWalkthroughStep()
    }

    public func finishWalkthrough() {
        activeWalkthroughSteps.removeAll()
        currentWalkthroughIndex = 0
        activeWalkthroughDisplayBounds = nil
        annotations.removeAll()
        cursorBubbleText = ""
        if isSummoned {
            state = .summoned
            scheduleHUDAutoHide()
        }
    }

    private func presentCurrentWalkthroughStep() {
        guard currentWalkthroughIndex >= 0, currentWalkthroughIndex < activeWalkthroughSteps.count else { return }
        let step = activeWalkthroughSteps[currentWalkthroughIndex]
        let total = activeWalkthroughSteps.count
        let badgeLabel = "Step \(step.stepNumber)/\(total): \(step.title)"

        var stepAnnotations: [OverlayAnnotation] = []
        if let rect = step.rect {
            stepAnnotations.append(OverlayAnnotation(kind: .box, rect: rect, label: badgeLabel))
        }
        if let from = step.arrowFrom, let to = step.arrowTo {
            stepAnnotations.append(
                OverlayAnnotation(
                    kind: .arrow,
                    startPoint: from,
                    endPoint: to,
                    label: step.rect == nil ? badgeLabel : nil
                )
            )
        }
        annotations = stepAnnotations
        cursorBubbleText = "\(badgeLabel) — \(step.detail)"
        state = .guiding(badgeLabel)

        if let focus = step.focusPoint {
            let perch = NormalizedPoint(
                x: min(max(focus.x + 36, 36), 940),
                y: min(max(focus.y - 22, 42), 920)
            )
            let bounds = activeWalkthroughDisplayBounds
            Task { [weak self] in
                await self?.glideCompanion(to: perch, duration: 0.28, displayBounds: bounds)
            }
        }
    }

    public func dismissResponseCard() {
        talkBackEngine.stop()
        dismiss()
    }

    // MARK: - Notch Drag-and-Drop Attachments

    public func attachDroppedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var added = 0
        for url in urls {
            if pendingAttachments.count >= 4 { break }
            if pendingAttachments.contains(where: { $0.fileURL == url }) { continue }
            if let attachment = NotchAttachment.load(from: url) {
                pendingAttachments.append(attachment)
                added += 1
            }
        }
        if added > 0 {
            selectedNotchTab = .chat
            if notchPresentation == .peeking {
                engageNotchChatFromPeek()
            } else if notchPresentation == .hidden {
                summon()
            }
            performNotchHaptic(.generic)
        }
    }

    public func attachDroppedImage(_ image: NSImage, name: String = "Dropped Image.jpg") {
        guard pendingAttachments.count < 4,
              let attachment = NotchAttachment.fromImage(image, name: name) else { return }
        pendingAttachments.append(attachment)
        selectedNotchTab = .chat
        if notchPresentation == .peeking {
            engageNotchChatFromPeek()
        } else if notchPresentation == .hidden {
            summon()
        }
        performNotchHaptic(.generic)
    }

    public func attachDroppedText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, pendingAttachments.count < 4 else { return }
        pendingAttachments.append(NotchAttachment.fromDroppedText(trimmed))
        selectedNotchTab = .chat
        if notchPresentation == .peeking {
            engageNotchChatFromPeek()
        } else if notchPresentation == .hidden {
            summon()
        }
        performNotchHaptic(.generic)
    }

    public func removeAttachment(id: UUID) {
        pendingAttachments.removeAll { $0.id == id }
    }

    public func clearAttachments() {
        pendingAttachments.removeAll()
    }

    // MARK: - Notch File Shelf & Private Clipboard Actions

    public func parkDroppedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let added = shelfStore.addFiles(urls)
        if added > 0 {
            selectedNotchTab = .tray
            if notchPresentation == .peeking {
                engageNotchChatFromPeek()
            } else if notchPresentation == .hidden {
                summon()
            }
            performNotchHaptic(.generic)
        }
    }

    public func parkDroppedImage(_ image: NSImage, name: String? = nil) {
        guard shelfStore.addImage(image, name: name) != nil else { return }
        selectedNotchTab = .tray
        if notchPresentation == .peeking {
            engageNotchChatFromPeek()
        } else if notchPresentation == .hidden {
            summon()
        }
        performNotchHaptic(.generic)
    }

    public func parkAttachmentOnShelf(_ attachment: NotchAttachment) {
        if let url = attachment.fileURL {
            shelfStore.addFiles([url])
            performNotchHaptic(.alignment)
        } else if let data = attachment.inlineData, let img = NSImage(data: data) {
            shelfStore.addImage(img, name: attachment.name)
            performNotchHaptic(.alignment)
        }
    }

    public func askKiteAboutShelfItem(_ item: ShelfItem) {
        guard item.existsOnDisk else {
            shelfStore.pruneMissingFiles()
            return
        }
        if pendingAttachments.count < 4,
           !pendingAttachments.contains(where: { $0.fileURL?.standardizedFileURL == item.fileURL.standardizedFileURL }),
           let attachment = NotchAttachment.load(from: item.fileURL) {
            pendingAttachments.append(attachment)
        }
        selectedNotchTab = .chat
        if notchPresentation == .peeking {
            engageNotchChatFromPeek()
        } else if notchPresentation == .hidden {
            summon()
        }
        performNotchHaptic(.alignment)
    }

    public func copyClipboardEntry(_ entry: ClipboardEntry) {
        clipboardService.copyEntryToPasteboard(entry)
        performNotchHaptic(.alignment)
        cursorBubbleText = "Copied to clipboard"
        scheduleBubbleAutoHide(for: cursorBubbleText, isQuickActionCompletion: true)
    }

    public func pasteClipboardEntry(_ entry: ClipboardEntry) {
        clipboardService.copyEntryToPasteboard(entry)
        performNotchHaptic(.alignment)
        isNotchPinned = false
        dismiss()

        if DesktopInputExecutor.hasAccessibilityPermission() {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let self else { return }
                let action = DesktopAction(kind: .pressKey(keys: ["cmd", "v"]), intent: "Paste clipboard item")
                _ = try? await self.inputExecutor.execute(action, displayBounds: .zero)
            }
        } else {
            cursorBubbleText = "Copied — press ⌘V to paste"
            scheduleBubbleAutoHide(for: cursorBubbleText, isQuickActionCompletion: true)
        }
    }

    public func runClipboardAIAction(_ action: ClipboardAIAction, on entry: ClipboardEntry) {
        let attachment: NotchAttachment?
        switch entry.kind {
        case .text:
            if let text = entry.text {
                attachment = NotchAttachment.fromDroppedText(text)
            } else {
                attachment = nil
            }
        case .image:
            if let data = entry.imageJPEGData, let img = NSImage(data: data) {
                attachment = NotchAttachment.fromImage(img, name: "Clipboard Image.jpg")
            } else {
                attachment = nil
            }
        }
        guard let attachment else { return }
        pendingAttachments = [attachment]
        selectedNotchTab = .chat
        if notchPresentation == .peeking {
            engageNotchChatFromPeek()
        } else if notchPresentation == .hidden {
            summon()
        }
        promptText = action.prompt
        performNotchHaptic(.alignment)
        submitPrompt()
    }

    // MARK: - On-Device Vision OCR & Quick Look

    public func previewShelfItem(_ item: ShelfItem) {
        guard item.existsOnDisk else {
            shelfStore.pruneMissingFiles()
            return
        }
        performNotchHaptic(.alignment)
        QuickLookPreviewController.shared.preview(url: item.fileURL)
    }

    public func extractTextFromShelfItem(_ item: ShelfItem) {
        guard item.isImage, item.existsOnDisk else { return }
        performNotchHaptic(.alignment)
        let url = item.fileURL
        let itemName = item.name
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let extracted = try await VisionOCRService.extractText(from: url)
                let words = extracted.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
                self.clipboardService.recordExtractedText(extracted, sourceLabel: "OCR · \(itemName)")
                self.performNotchHaptic(.generic)
                self.cursorBubbleText = "Copied \(words) word\(words == 1 ? "" : "s") from \(itemName)"
                self.scheduleBubbleAutoHide(for: self.cursorBubbleText, isQuickActionCompletion: true)
            } catch {
                self.cursorBubbleText = "No text detected in \(itemName)"
                self.scheduleBubbleAutoHide(for: self.cursorBubbleText, isQuickActionCompletion: true)
            }
        }
    }

    public func extractTextFromClipboardEntry(_ entry: ClipboardEntry) {
        guard entry.kind == .image, let data = entry.imageJPEGData else { return }
        performNotchHaptic(.alignment)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let extracted = try await VisionOCRService.extractText(from: data)
                let words = extracted.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
                self.clipboardService.recordExtractedText(extracted, sourceLabel: "OCR")
                self.performNotchHaptic(.generic)
                self.cursorBubbleText = "Copied \(words) word\(words == 1 ? "" : "s") from image"
                self.scheduleBubbleAutoHide(for: self.cursorBubbleText, isQuickActionCompletion: true)
            } catch {
                self.cursorBubbleText = "No text detected in image"
                self.scheduleBubbleAutoHide(for: self.cursorBubbleText, isQuickActionCompletion: true)
            }
        }
    }

    public func extractTextFromSelectedRegion() {
        guard let region = selectedRegion else { return }
        performNotchHaptic(.alignment)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await self.screenService.captureSnapshot(
                    settings: self.settings,
                    preferredApp: self.lastExternalApp,
                    overrideCursorPoint: self.pinnedCursorPoint,
                    highlightRegion: region
                )
                let extracted = try await VisionOCRService.extractText(from: snapshot.jpegData)
                let words = extracted.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
                self.clipboardService.recordExtractedText(extracted, sourceLabel: "Screen OCR")
                self.selectedRegion = nil
                self.performNotchHaptic(.generic)
                self.cursorBubbleText = "Copied \(words) word\(words == 1 ? "" : "s") from selection"
                self.scheduleBubbleAutoHide(for: self.cursorBubbleText, isQuickActionCompletion: true)
            } catch {
                self.cursorBubbleText = "No text detected in selection"
                self.scheduleBubbleAutoHide(for: self.cursorBubbleText, isQuickActionCompletion: true)
            }
        }
    }

    public func snapSelectedRegionToShelf() {
        guard let region = selectedRegion else {
            beginRegionSelect()
            return
        }
        performNotchHaptic(.alignment)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await self.screenService.captureSnapshot(
                    settings: self.settings,
                    preferredApp: self.lastExternalApp,
                    overrideCursorPoint: self.pinnedCursorPoint,
                    highlightRegion: region
                )
                guard let image = NSImage(data: snapshot.jpegData) else { return }
                let snapName = "Snap-\(Int(Date().timeIntervalSince1970)).png"
                if self.shelfStore.addImage(image, name: snapName) != nil {
                    self.selectedRegion = nil
                    self.selectedNotchTab = .tray
                    self.performNotchHaptic(.generic)
                    self.cursorBubbleText = "Saved snap to File Shelf"
                    self.scheduleBubbleAutoHide(for: self.cursorBubbleText, isQuickActionCompletion: true)
                }
            } catch {
                self.cursorBubbleText = "Could not capture selection"
                self.scheduleBubbleAutoHide(for: self.cursorBubbleText, isQuickActionCompletion: true)
            }
        }
    }

    @discardableResult
    public func executeInstantCommand(_ command: InstantCommandResult) -> Bool {
        switch command {
        case .math(_, let formatted), .unitConversion(_, let formatted):
            clipboardService.recordExtractedText(formatted, sourceLabel: "Kite Calc")
            promptText = ""
            performNotchHaptic(.generic)
            cursorBubbleText = "Copied \(formatted)"
            scheduleBubbleAutoHide(for: cursorBubbleText, isQuickActionCompletion: true)
            return true
        case .timer(let minutes, let label):
            focusTimer.start(minutes: minutes, label: label)
            promptText = ""
            selectedNotchTab = .media
            performNotchHaptic(.generic)
            return true
        case .openApp(let name):
            promptText = ""
            performNotchHaptic(.alignment)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let action = DesktopAction(kind: .openApp(name: name), intent: "Open \(name)")
                _ = try? await self.inputExecutor.execute(action, displayBounds: .zero)
            }
            return true
        case .builtInSlash(let action):
            promptText = ""
            performNotchHaptic(.alignment)
            switch action {
            case .ocr:
                if selectedRegion != nil {
                    extractTextFromSelectedRegion()
                } else {
                    beginRegionSelect()
                }
            case .snap:
                snapSelectedRegionToShelf()
            case .voice:
                toggleLiveSession()
            case .newChat:
                startNewChat()
            case .clearHighlights:
                dismissBubbleAndHighlights()
            }
            return true
        }
    }

    public func startNewChat() {
        talkBackEngine.stop()
        stopGuidedTour(returnToCursor: true)
        activeWalkthroughSteps.removeAll()
        currentWalkthroughIndex = 0
        activeHighlightedSlideID = nil
        activeAssistantMessageID = nil
        activeChatThreadID = nil
        chatMessages.removeAll()
        pendingAttachments.removeAll()
        if chatThreads.isEmpty {
            chatHistoryStore.clear()
        } else {
            chatHistoryStore.saveThreads(chatThreads, activeThreadID: nil)
        }
        guideHistory.removeAll()
        lastAssistantMessage = ""
        cursorBubbleText = ""
        selectedRegion = nil
        annotations.removeAll()
        isChatExpanded = true
        if isSummoned && !isLiveSessionActive {
            state = .summoned
        }
    }

    public func selectChatThread(id: UUID) {
        guard let thread = chatThreads.first(where: { $0.id == id }) else { return }
        talkBackEngine.stop()
        stopGuidedTour(returnToCursor: false)
        activeWalkthroughSteps.removeAll()
        currentWalkthroughIndex = 0
        activeHighlightedSlideID = nil
        activeAssistantMessageID = nil
        annotations.removeAll()
        selectedRegion = nil
        activeChatThreadID = thread.id
        chatMessages = thread.messages
        lastAssistantMessage = thread.messages.last(where: { $0.role == .assistant })?.text ?? ""
        chatHistoryStore.saveThreads(chatThreads, activeThreadID: thread.id)
        isChatExpanded = true
        performNotchHaptic(.alignment)
    }

    public func deleteChatThread(id: UUID) {
        chatThreads.removeAll { $0.id == id }
        if activeChatThreadID == id {
            if let next = chatThreads.first {
                activeChatThreadID = next.id
                chatMessages = next.messages
                lastAssistantMessage = next.messages.last(where: { $0.role == .assistant })?.text ?? ""
            } else {
                activeChatThreadID = nil
                chatMessages.removeAll()
                lastAssistantMessage = ""
            }
            activeAssistantMessageID = nil
            activeHighlightedSlideID = nil
        }
        if chatThreads.isEmpty {
            chatHistoryStore.clear()
        } else {
            chatHistoryStore.saveThreads(chatThreads, activeThreadID: activeChatThreadID)
        }
        performNotchHaptic(.alignment)
    }

    public func filteredChatThreads(query: String) -> [KiteChatThread] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return chatThreads }
        return chatThreads.filter { $0.matches(query: trimmed) }
    }

    private func persistActiveThread() {
        guard !chatMessages.isEmpty else {
            chatHistoryStore.saveThreads(chatThreads, activeThreadID: activeChatThreadID)
            return
        }
        let now = Date()
        if let activeID = activeChatThreadID,
           let idx = chatThreads.firstIndex(where: { $0.id == activeID }) {
            var thread = chatThreads.remove(at: idx)
            thread.messages = chatMessages
            thread.updatedAt = now
            if thread.title == "New Chat" || thread.title.isEmpty {
                thread.title = KiteChatThread.suggestedTitle(from: chatMessages)
            }
            chatThreads.insert(thread, at: 0)
        } else {
            let thread = KiteChatThread(
                title: KiteChatThread.suggestedTitle(from: chatMessages),
                messages: chatMessages,
                createdAt: chatMessages.first?.timestamp ?? now,
                updatedAt: now
            )
            chatThreads.insert(thread, at: 0)
            activeChatThreadID = thread.id
        }
        if chatThreads.count > ChatHistoryStore.maxStoredThreads {
            chatThreads = Array(chatThreads.prefix(ChatHistoryStore.maxStoredThreads))
        }
        chatHistoryStore.saveThreads(chatThreads, activeThreadID: activeChatThreadID)
    }

    public func resetGuideConversation() {
        startNewChat()
    }

    private func beginUserTurnInChat(
        _ text: String,
        attachmentNames: [String] = [],
        attachmentThumbnails: [Data] = []
    ) {
        activeAssistantMessageID = nil
        isChatExpanded = true
        chatMessages.append(
            KiteChatMessage(
                role: .user,
                text: text,
                attachmentNames: attachmentNames,
                attachmentThumbnails: attachmentThumbnails
            )
        )
        if chatMessages.count > 40 {
            chatMessages.removeFirst(chatMessages.count - 40)
        }
        persistActiveThread()
    }

    private static func makeAttachmentThumbnails(from attachments: [NotchAttachment]) -> [Data] {
        var thumbs: [Data] = []
        for attachment in attachments where attachment.kind == .image {
            guard let data = attachment.inlineData,
                  let image = NSImage(data: data) else { continue }
            var proposed = CGRect(origin: .zero, size: image.size)
            guard let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { continue }
            let w = CGFloat(cgImage.width)
            let h = CGFloat(cgImage.height)
            guard w > 0, h > 0 else { continue }
            let maxDim: CGFloat = 240
            let scale = min(1.0, maxDim / max(w, h))
            let targetW = max(1, Int((w * scale).rounded()))
            let targetH = max(1, Int((h * scale).rounded()))
            let rep: NSBitmapImageRep
            if let ctx = CGContext(
                data: nil,
                width: targetW,
                height: targetH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
                rep = ctx.makeImage().map { NSBitmapImageRep(cgImage: $0) } ?? NSBitmapImageRep(cgImage: cgImage)
            } else {
                rep = NSBitmapImageRep(cgImage: cgImage)
            }
            if let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.65]),
               jpeg.count <= 48_000 {
                thumbs.append(jpeg)
            }
            if thumbs.count >= 3 { break }
        }
        return thumbs
    }

    private func upsertAssistantChatMessage(
        text: String,
        tourStops: [GuidedTourStop]? = nil,
        walkthroughSteps: [WalkthroughStep]? = nil,
        highlightRect: NormalizedRect? = nil,
        highlightLabel: String? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let activeID = activeAssistantMessageID,
           let idx = chatMessages.firstIndex(where: { $0.id == activeID }) {
            if !trimmed.isEmpty { chatMessages[idx].text = text }
            if let tourStops { chatMessages[idx].tourStops = tourStops }
            if let walkthroughSteps { chatMessages[idx].walkthroughSteps = walkthroughSteps }
            if let highlightRect { chatMessages[idx].highlightRect = highlightRect }
            if let highlightLabel { chatMessages[idx].highlightLabel = highlightLabel }
        } else {
            let msg = KiteChatMessage(
                role: .assistant,
                text: text,
                tourStops: tourStops ?? [],
                walkthroughSteps: walkthroughSteps ?? [],
                highlightRect: highlightRect,
                highlightLabel: highlightLabel
            )
            activeAssistantMessageID = msg.id
            chatMessages.append(msg)
            if chatMessages.count > 40 {
                chatMessages.removeFirst(chatMessages.count - 40)
            }
        }
        isChatExpanded = true
        persistActiveThread()
    }

    /// Formats recent multi-turn chat messages (including slide/spot details) as context for follow-up questions.
    public func buildConversationContext(maxMessages: Int = 10) -> [String] {
        // Exclude the just-appended user turn (already sent as User Goal) and empty streaming placeholders
        let prior = chatMessages.dropLast(1).suffix(maxMessages)
        var lines: [String] = []
        for msg in prior {
            let prefix = msg.role == .user ? "User" : "Kite"
            var body = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !msg.tourStops.isEmpty {
                let stopsSummary = msg.tourStops.enumerated()
                    .map { "[\($0.offset + 1) \($0.element.title): \($0.element.callout)]" }
                    .joined(separator: " ")
                body = body.isEmpty ? stopsSummary : "\(body) | Slides: \(stopsSummary)"
            }
            if !body.isEmpty {
                lines.append("\(prefix): \(body.prefix(320))")
            }
        }
        return lines
    }

    /// Re-focuses any slide/spot from a past or active Guided Tour directly from the Notch Chat!
    public func focusTourStop(_ stop: GuidedTourStop) {
        cancelAutoHideTimers()
        returnGlideTask?.cancel()
        returnGlideTask = nil
        isReturningToCursor = false
        stopGuidedTour(returnToCursor: false)
        activeHighlightedSlideID = stop.id
        anchorStarAtTarget(holdSeconds: 2.8)
        annotations.removeAll()

        let perch: NormalizedPoint
        if let rect = stop.rect {
            let preferRight = rect.x + rect.width < 760
            let px = preferRight ? min(rect.x + rect.width + 18, 955) : max(rect.x - 18, 45)
            let py = min(max(rect.y + min(rect.height * 0.35, 36), 44), 920)
            perch = NormalizedPoint(x: px, y: py)
            annotations = [OverlayAnnotation(kind: .box, rect: rect, label: stop.title)]
        } else {
            perch = NormalizedPoint(
                x: min(max(stop.point.x + 18, 42), 950),
                y: min(max(stop.point.y - 10, 42), 920)
            )
            spawnClickRipple(at: stop.point)
        }

        cursorBubbleText = stop.callout
        state = .guiding(stop.title)
        let bounds = lastCaptureDisplayBounds
        Task { [weak self] in
            await self?.glideCompanion(to: perch, duration: 0.42, displayBounds: bounds)
        }
        scheduleBubbleAutoHide(for: stop.callout, isQuickActionCompletion: false)
    }

    /// Re-focuses any single highlight box attached to a chat message!
    public func focusHighlight(rect: NormalizedRect, label: String?) {
        cancelAutoHideTimers()
        returnGlideTask?.cancel()
        returnGlideTask = nil
        isReturningToCursor = false
        stopGuidedTour(returnToCursor: false)
        anchorStarAtTarget(holdSeconds: 2.8)
        annotations = [OverlayAnnotation(kind: .box, rect: rect, label: label)]
        let perch = NormalizedPoint(
            x: min(rect.x + rect.width + 18, 955),
            y: min(max(rect.y + min(rect.height * 0.35, 36), 44), 920)
        )
        if let label, !label.isEmpty {
            cursorBubbleText = label
            state = .guiding(label)
        }
        let bounds = lastCaptureDisplayBounds
        Task { [weak self] in
            await self?.glideCompanion(to: perch, duration: 0.42, displayBounds: bounds)
        }
    }

    /// Anchors the Kite Star beside a highlighted spot with a protected dwell hold so casual mouse movement
    /// doesn't immediately yank the star away.
    public func anchorStarAtTarget(holdSeconds: TimeInterval = 2.6) {
        returnGlideTask?.cancel()
        returnGlideTask = nil
        isReturningToCursor = false
        isStarAnchoredToTarget = true
        anchorStartMouseLocation = NSEvent.mouseLocation
        anchorHoldUntil = Date().addingTimeInterval(holdSeconds)
    }

    /// Smoothly glides the Kite Star from its current on-screen perch back to the live moving mouse cursor
    /// instead of snapping instantaneously.
    public func smoothReturnStarToCursor(duration: TimeInterval = 0.38) {
        returnGlideTask?.cancel()
        isStarAnchoredToTarget = false
        anchorStartMouseLocation = nil
        anchorHoldUntil = .distantPast
        isReturningToCursor = true

        let startScreen = currentStarScreenPointCache
        returnGlideTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isReturningToCursor = false
                self.returnGlideTask = nil
            }
            let startTime = ProcessInfo.processInfo.systemUptime
            let clampedDuration = max(0.18, duration)

            while !Task.isCancelled {
                let elapsed = ProcessInfo.processInfo.systemUptime - startTime
                let rawT = min(max(elapsed / clampedDuration, 0), 1)
                // Silky ease-out quartic curve converging onto the LIVE moving mouse cursor
                let eased = 1.0 - pow(1.0 - rawT, 4.0)
                let liveTarget = self.currentStarScreenPoint()
                let dist = hypot(liveTarget.x - startScreen.x, liveTarget.y - startScreen.y)
                let arcLift = sin(rawT * .pi) * min(20.0, dist * 0.06)

                let pt = NSPoint(
                    x: startScreen.x + (liveTarget.x - startScreen.x) * eased,
                    y: startScreen.y + (liveTarget.y - startScreen.y) * eased + arcLift
                )
                self.currentStarScreenPointCache = pt
                self.onStarScreenPointChanged?(pt)

                if rawT >= 1.0 || hypot(liveTarget.x - pt.x, liveTarget.y - pt.y) < 1.2 {
                    self.currentStarScreenPointCache = liveTarget
                    self.onStarScreenPointChanged?(liveTarget)
                    break
                }
                try? await Task.sleep(nanoseconds: 8_000_000) // ~120fps fluid return
            }
        }
    }

    /// Re-focuses any step from a Walkthrough directly from the Notch Chat!
    public func focusWalkthroughStep(at index: Int, in steps: [WalkthroughStep]) {
        guard index >= 0, index < steps.count else { return }
        activeWalkthroughSteps = steps
        currentWalkthroughIndex = index
        activeWalkthroughDisplayBounds = lastCaptureDisplayBounds
        presentCurrentWalkthroughStep()
    }

    public func toggleSpeakCurrentResponse() {
        if talkBackEngine.isSpeaking {
            talkBackEngine.stop()
        } else if !lastAssistantMessage.isEmpty {
            talkBackEngine.speak(lastAssistantMessage)
        }
    }

    public func beginRegionSelect() {
        if !isSummoned {
            summon()
        }
        isSelectingRegion = true
        state = .guiding("Drag to select any area on screen (Esc to cancel)")
    }

    public func completeRegionSelect(_ rect: NormalizedRect) {
        isSelectingRegion = false
        selectedRegion = rect
        annotations.removeAll()
        annotations.append(OverlayAnnotation(kind: .box, rect: rect, label: "Selected Region"))
        state = .summoned
        let goal = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        if goal.isEmpty {
            // Instantly inspect the selected region like Circle-to-Search / Chromebook Magic Pointer!
            selectMode(.guide)
            runGuideTask(goal: "Explain what is inside my selected region concisely and helpfully.")
        } else {
            submitPrompt()
        }
    }

    public func cancelRegionSelect() {
        isSelectingRegion = false
        if isSummoned {
            state = .summoned
        }
    }

    public func insertLastResponseIntoActiveApp() {
        let text = lastAssistantMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            reactivateExternalAppIfNeeded()
            try? await Task.sleep(nanoseconds: 140_000_000)
            let bounds = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            _ = try? await inputExecutor.execute(
                DesktopAction(kind: .insertText(text: text), intent: "Inserting Gemini response"),
                displayBounds: bounds
            )
            appendLog(.action, "Inserted response into \(activeTargetAppName.isEmpty ? "active app" : activeTargetAppName).")
        }
    }

    public func escalateLastGoalToAutomation() {
        let goal = !lastPromptGoal.isEmpty ? lastPromptGoal : promptText
        guard !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        selectMode(.computerUse)
        runComputerUseTask(goal: goal)
    }

    public func selectMode(_ newMode: KiteMode) {
        if newMode != .liveVoice && isLiveSessionActive {
            stopLiveSession()
        }
        mode = newMode
    }

    public func runQuickAction(_ quick: KiteQuickAction) {
        selectMode(.guide)
        promptText = quick.prompt
        submitPrompt()
    }

    public func runContextChip(_ chip: ContextQuickChip) {
        noteHUDInteraction()
        promptText = chip.prompt
        submitPrompt()
    }

    public func toggleLiveScreenShare() {
        isLiveScreenShareEnabled.toggle()
        guard isLiveSessionActive else { return }
        if isLiveScreenShareEnabled && ScreenContextService.hasScreenRecordingPermission() {
            screenService.startLiveFrameStream(settings: settings) { [weak self] snapshot in
                self?.liveClient.sendScreenFrame(snapshot.jpegData)
            }
            appendLog(.system, "Live screen sharing resumed.")
        } else {
            screenService.stopLiveFrameStream()
            appendLog(.system, "Live screen sharing paused (voice only).")
        }
    }

    // MARK: - Permissions

    /// Refreshes macOS permission states using strictly non-prompting APIs
    /// so opening Settings, switching apps, or polling never pops up system dialogs.
    public func refreshPermissions() {
        hasScreenPermission = ScreenContextService.hasScreenRecordingPermission()
        hasAccessibilityPermission = DesktopInputExecutor.hasAccessibilityPermission()
        hasMicrophonePermission = LiveAudioEngine.hasMicrophonePermission()
        hasSpeechPermission = DictationEngine.hasSpeechPermission()
    }

    public func checkForUpdates() async {
        updateStatus = .checking
        let result = await updateChecker.checkForUpdates()
        updateStatus = result
    }

    // MARK: - Live Speech-to-Text Dictation into the Prompt Bar

    public func toggleDictation() {
        if isDictating {
            stopDictation(submit: true)
        } else {
            Task { await startDictation() }
        }
    }

    public func startDictation() async {
        if !isSummoned {
            summon()
        }
        if isLiveSessionActive {
            stopLiveSession()
        }
        talkBackEngine.stop()
        if mode == .liveVoice {
            mode = .guide
        }

        do {
            promptText = ""
            isDictating = true
            state = .listening
            try await dictationEngine.start()
            refreshPermissions()
        } catch {
            isDictating = false
            refreshPermissions()
            state = .error(error.localizedDescription)
            appendLog(.system, error.localizedDescription)
        }
    }

    public func stopDictation(submit: Bool) {
        guard isDictating else { return }
        isDictating = false
        dictationEngine.stop(submitTranscript: submit)
        if !submit && isSummoned {
            state = .summoned
        }
    }

    private func configureDictationCallbacks() {
        dictationEngine.onPartialTranscript = { [weak self] text in
            self?.promptText = text
        }
        dictationEngine.onAudioLevel = { [weak self] level in
            self?.inputAudioLevel = level
        }
        dictationEngine.onFinished = { [weak self] finalText in
            guard let self else { return }
            self.isDictating = false
            self.inputAudioLevel = 0
            self.promptText = finalText
            self.submitPrompt()
        }
        dictationEngine.onError = { [weak self] error in
            guard let self else { return }
            self.isDictating = false
            self.inputAudioLevel = 0
            self.state = .error(error.localizedDescription)
            self.appendLog(.system, "Dictation error: \(error.localizedDescription)")
        }
    }

    // MARK: - Primary Command Submission (Guide or Computer Use or Text into Live)

    public func submitPrompt() {
        cancelAutoHideTimers()
        stopGuidedTour(returnToCursor: false)
        isStarAnchoredToTarget = false
        if isDictating {
            dictationEngine.stop(submitTranscript: false)
            isDictating = false
            inputAudioLevel = 0
        }
        let rawTrimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachmentsToSend = pendingAttachments
        guard !rawTrimmed.isEmpty || !attachmentsToSend.isEmpty else { return }

        // Execute 0ms local math, unit conversions, and built-in slash commands without calling Gemini
        if attachmentsToSend.isEmpty, let instant = InstantCommandEngine.evaluate(rawTrimmed) {
            executeInstantCommand(instant)
            return
        }

        let trimmed = rawTrimmed.isEmpty
            ? "Explain and help me with the attached file(s)."
            : rawTrimmed
        promptText = ""
        pendingAttachments = []
        cursorBubbleText = ""
        let thumbnails = Self.makeAttachmentThumbnails(from: attachmentsToSend)
        beginUserTurnInChat(
            trimmed,
            attachmentNames: attachmentsToSend.map(\.name),
            attachmentThumbnails: thumbnails
        )

        // Check custom saved workflows first (exact trigger, /trigger, or "trigger: extra")
        if let match = MemoryAndWorkflowStore.matchWorkflow(for: trimmed, in: memoryStore.workflows) {
            appendLog(.user, "\(trimmed) [Workflow: \(match.workflow.name)]")
            if isLiveSessionActive {
                stopLiveSession()
            }
            let effective = match.workflow.preferredMode
            if effective == .guide {
                runGuideTask(goal: match.expandedGoal, attachments: attachmentsToSend)
            } else {
                runComputerUseTask(
                    goal: match.expandedGoal,
                    effectiveMode: effective == .computerUse ? .computerUse : .auto,
                    attachments: attachmentsToSend
                )
            }
            return
        }

        appendLog(.user, trimmed)

        // Only route text into Live WebSocket when actually in Live Voice mode!
        if mode == .liveVoice && isLiveSessionActive {
            Task {
                state = .thinking("Sending to Gemini Live…")
                do {
                    try await liveClient.sendTextPrompt(trimmed)
                } catch {
                    state = .error(error.localizedDescription)
                }
            }
            return
        }

        // If user switched to Guide or Computer Use while Live was still open, stop Live cleanly
        if isLiveSessionActive {
            stopLiveSession()
        }

        switch mode {
        case .liveVoice:
            Task {
                await startLiveSession()
                guard isLiveSessionActive else { return }
                try? await liveClient.sendTextPrompt(trimmed)
            }
        case .guide:
            runGuideTask(goal: trimmed, attachments: attachmentsToSend)
        case .auto:
            runComputerUseTask(goal: trimmed, effectiveMode: .auto, attachments: attachmentsToSend)
        case .computerUse:
            runComputerUseTask(goal: trimmed, effectiveMode: .computerUse, attachments: attachmentsToSend)
        }
    }

    public func runWorkflow(_ workflow: KiteWorkflow, extraInput: String = "") {
        if !isSummoned {
            summon()
        }
        if isLiveSessionActive {
            stopLiveSession()
        }
        let expanded: String
        let trimmedExtra = extraInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if workflow.instructions.contains("{input}") {
            expanded = workflow.instructions.replacingOccurrences(of: "{input}", with: trimmedExtra)
        } else if trimmedExtra.isEmpty {
            expanded = workflow.instructions
        } else {
            expanded = "\(workflow.instructions)\nAdditional user context: \(trimmedExtra)"
        }
        appendLog(.user, "Workflow: \(workflow.name)")
        if workflow.preferredMode == .guide {
            runGuideTask(goal: expanded)
        } else {
            runComputerUseTask(goal: expanded, effectiveMode: workflow.preferredMode == .computerUse ? .computerUse : .auto)
        }
    }

    public static func matchingAppModeRule(
        appName: String,
        bundleID: String?,
        rules: [AppModeRule]
    ) -> AppModeRule? {
        rules.first { $0.matches(appName: appName, bundleID: bundleID) }
    }

    public func applyAppModeRuleIfMatched(appName: String, bundleID: String?) {
        if let rule = Self.matchingAppModeRule(
            appName: appName,
            bundleID: bundleID,
            rules: settings.appModeRules
        ) {
            activeAppRuleName = rule.appMatch
            if !isAutomationRunning && !isLiveSessionActive && !isDictating {
                mode = rule.preferredMode
            }
        } else {
            activeAppRuleName = nil
        }
    }

    private func activeMemoryContext() -> String {
        var sections: [String] = []
        if settings.enableLocalMemory {
            let mem = MemoryAndWorkflowStore.formatMemoryPromptSection(memories: memoryStore.memories)
            if !mem.isEmpty {
                sections.append(mem)
            }
        }
        if let rule = Self.matchingAppModeRule(
            appName: activeTargetAppName,
            bundleID: activeTargetBundleID,
            rules: settings.appModeRules
        ) {
            let custom = rule.customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
            if !custom.isEmpty {
                sections.append("APP-SPECIFIC INSTRUCTIONS FOR \(rule.appMatch):\n\(custom)")
            }
        }
        return sections.joined(separator: "\n\n")
    }

    private func executeLocalMemoryOrWorkflowAction(_ action: DesktopAction) -> String? {
        switch action.kind {
        case .saveMemory(let content, let category):
            if let item = memoryStore.addMemory(content: content, category: category) {
                return "Remembered: \(item.content)"
            }
            return "Nothing to remember."
        case .forgetMemory(let query):
            let removed = memoryStore.forgetMemories(matching: query)
            return removed > 0
                ? "Forgot \(removed) matching \(removed == 1 ? "memory" : "memories")."
                : "No saved memories matched \"\(query)\"."
        case .saveWorkflow(let name, let trigger, let instructions, let mode):
            if let wf = memoryStore.upsertWorkflow(name: name, trigger: trigger, instructions: instructions, preferredMode: mode) {
                return "Saved workflow \"\(wf.name)\" (trigger: /\(wf.trigger))."
            }
            return "Could not save workflow."
        default:
            return nil
        }
    }

    // MARK: - Mode 1: Gemini Live Voice + Continuous Screen Context

    public func toggleLiveSession() {
        if isLiveSessionActive {
            stopLiveSession()
        } else {
            Task { await startLiveSession() }
        }
    }

    public func startLiveSession() async {
        guard !isLiveSessionActive else { return }
        guard authManager.hasValidConfiguration(for: settings) else {
            state = .error("Configure your Gemini API key or Google Cloud Vertex project in Settings.")
            return
        }

        if !LiveAudioEngine.hasMicrophonePermission() {
            let granted = await LiveAudioEngine.requestMicrophonePermission()
            refreshPermissions()
            guard granted else {
                state = .error("Microphone permission is required for Live Voice mode.")
                return
            }
        }

        mode = .liveVoice
        state = .thinking("Connecting to Gemini Live…")

        do {
            do {
                try await liveClient.connect(settings: settings)
            } catch {
                // Auto-discover a `bidiGenerateContent`-capable Live model on the user's account and retry once!
                if settings.authMode == .apiKey,
                   let models = try? await authManager.fetchAvailableModels(for: settings),
                   let fallbackModel = models.liveModels.first(where: { $0 != settings.liveModel }) {
                    appendLog(.system, "Live model '\(settings.liveModel)' unavailable; switching to '\(fallbackModel)'…")
                    settings.liveModel = fallbackModel
                    state = .thinking("Connecting (\(fallbackModel))…")
                    try await liveClient.connect(settings: settings)
                } else {
                    throw error
                }
            }
            try audioEngine.start()

            audioEngine.onAudioChunk = { [weak self] chunk in
                self?.liveClient.sendAudioChunk(chunk)
            }
            audioEngine.onInputLevel = { [weak self] level in
                Task { @MainActor in
                    self?.inputAudioLevel = Double(level)
                }
            }
            audioEngine.onOutputLevel = { [weak self] level in
                Task { @MainActor in
                    self?.outputAudioLevel = Double(level)
                }
            }

            if isLiveScreenShareEnabled && ScreenContextService.hasScreenRecordingPermission() {
                screenService.startLiveFrameStream(settings: settings) { [weak self] snapshot in
                    self?.liveClient.sendScreenFrame(snapshot.jpegData)
                }
            }

            isLiveSessionActive = true
            state = .listening
            appendLog(.system, "Connected to Gemini Live (\(settings.liveModel)). Watching screen & listening.")
        } catch {
            stopLiveSession()
            state = .error(error.localizedDescription)
            appendLog(.system, "Live connection failed: \(error.localizedDescription)")
        }
    }

    public func toggleLiveMicMuted() {
        isLiveMicMuted.toggle()
        audioEngine.isMuted = isLiveMicMuted
        if isLiveMicMuted {
            inputAudioLevel = 0
        }
        performNotchHaptic(.alignment)
    }

    public func stopLiveSession() {
        screenService.stopLiveFrameStream()
        audioEngine.stop()
        audioEngine.isMuted = false
        liveClient.disconnect()
        isLiveSessionActive = false
        isLiveMicMuted = false
        inputAudioLevel = 0
        outputAudioLevel = 0
        if isSummoned {
            state = .summoned
        }
    }

    // MARK: - Mode 2: Single-Focus Cursor Guide & Annotate

    /// Enforces a single focused highlight box (never multiple scattered boxes):
    /// picks the box closest to `target` (the user's pinned cursor point), or the first box if no target.
    public static func selectSingleFocusedBox(from actions: [DesktopAction], near target: NormalizedPoint?) -> DesktopAction? {
        let boxes = actions.filter { action in
            if case .annotateBox = action.kind { return true }
            return false
        }
        guard !boxes.isEmpty else { return nil }
        guard let target else { return boxes.first }
        return boxes.min { a, b in
            let ca = a.targetPoint ?? NormalizedPoint(x: 500, y: 500)
            let cb = b.targetPoint ?? NormalizedPoint(x: 500, y: 500)
            return hypot(ca.x - target.x, ca.y - target.y) < hypot(cb.x - target.x, cb.y - target.y)
        }
    }

    public func runGuideTask(goal: String, attachments: [NotchAttachment] = []) {
        stopAgentTaskOnly()
        talkBackEngine.stop()
        lastPromptGoal = goal
        let regionToUse = selectedRegion
        let focusCursor = pinnedCursorPoint ?? currentCursorNormalizedPoint()
        coordLogger.info("Starting single-focus Guide & Annotate task")
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                self.cursorBubbleText = ""
                self.state = .thinking("Looking…")
                let snapshot = try await self.screenService.captureSnapshot(
                    settings: self.settings,
                    preferredApp: self.lastExternalApp,
                    overrideCursorPoint: focusCursor,
                    highlightRegion: regionToUse
                )
                self.lastCaptureDisplayBounds = snapshot.displayBounds
                try Task.checkCancellation()

                self.state = .thinking("Thinking…")
                let requestStart = Date()
                let output = try await self.computerUseAgent.streamNextActions(
                    goal: goal,
                    mode: .guide,
                    snapshot: snapshot,
                    history: self.buildConversationContext(),
                    settings: self.settings,
                    memoryContext: self.activeMemoryContext(),
                    attachments: attachments,
                    onTextUpdate: { [weak self] partial in
                        Task { @MainActor [weak self] in
                            self?.cursorBubbleText = partial
                            self?.lastAssistantMessage = partial
                            self?.upsertAssistantChatMessage(text: partial)
                        }
                    }
                )
                let elapsedMs = Int(Date().timeIntervalSince(requestStart) * 1000.0)
                self.recordTurnUsage(output.usage, latencyMs: elapsedMs)

                try Task.checkCancellation()

                // Strictly keep AT MOST ONE single focused highlight box on screen!
                self.annotations.removeAll()
                self.selectedRegion = nil

                var summaryText = output.text
                for action in output.actions {
                    if case .guidedTour(let stops, let summary) = action.kind {
                        self.startGuidedTour(stops, summary: summary, displayBounds: snapshot.displayBounds)
                        return
                    }
                    if case .showWalkthrough(let steps, let summary) = action.kind {
                        self.startWalkthrough(steps, summary: summary, displayBounds: snapshot.displayBounds)
                        return
                    }
                    if let localResult = self.executeLocalMemoryOrWorkflowAction(action) {
                        self.appendLog(.action, localResult)
                        if summaryText.isEmpty { summaryText = localResult }
                    } else if case .finish(let summary) = action.kind, summaryText.isEmpty {
                        summaryText = summary
                    }
                }

                var focusedLabel: String?
                if let singleBox = Self.selectSingleFocusedBox(from: output.actions, near: focusCursor) {
                    if case .annotateBox(let rect, let label) = singleBox.kind {
                        focusedLabel = label
                        self.annotations = [OverlayAnnotation(kind: .box, rect: rect, label: label)]
                        let perch = NormalizedPoint(x: min(rect.x + rect.width + 20, 945), y: max(rect.y - 10, 44))
                        self.anchorStarAtTarget(holdSeconds: 2.6)
                        await self.glideCompanion(to: perch, duration: 0.40, displayBounds: snapshot.displayBounds)
                    }
                } else if let region = regionToUse {
                    self.annotations = [OverlayAnnotation(kind: .box, rect: region, label: "Focused Area")]
                }

                if summaryText.isEmpty {
                    // Gemini returned only a highlight box without prose text — stream a fast plain-text explanation!
                    let fallback = try await self.computerUseAgent.streamTextAnswerFallback(
                        goal: goal,
                        highlightedLabel: focusedLabel,
                        snapshot: snapshot,
                        settings: self.settings,
                        memoryContext: self.activeMemoryContext(),
                        attachments: attachments,
                        onTextUpdate: { [weak self] partial in
                            Task { @MainActor [weak self] in
                                self?.cursorBubbleText = partial
                                self?.lastAssistantMessage = partial
                            }
                        }
                    )
                    summaryText = fallback
                }
                if summaryText.isEmpty, let focusedLabel, !focusedLabel.isEmpty {
                    summaryText = focusedLabel
                }
                if summaryText.isEmpty {
                    summaryText = "Analyzed what's on your screen."
                }

                self.lastAssistantMessage = summaryText
                self.cursorBubbleText = summaryText
                self.upsertAssistantChatMessage(
                    text: summaryText,
                    highlightRect: self.annotations.first?.rect,
                    highlightLabel: focusedLabel
                )
                self.appendLog(.gemini, summaryText)
                self.guideHistory.append("User: \(goal) → Gemini: \(summaryText.prefix(240))")
                if self.guideHistory.count > 8 {
                    self.guideHistory.removeFirst(self.guideHistory.count - 8)
                }

                if self.settings.speakResponsesAloud {
                    self.talkBackEngine.speak(summaryText)
                }

                if !self.annotations.isEmpty {
                    self.state = .guiding(focusedLabel ?? "Focused area")
                } else {
                    self.state = .summoned
                }
                self.scheduleBubbleAutoHide(for: summaryText, isQuickActionCompletion: false)
                self.scheduleHUDAutoHide()
                coordLogger.info("Single-focus Guide & Annotate task finished cleanly")
            } catch is CancellationError {
                self.state = .summoned
            } catch {
                coordLogger.error("Guide & Annotate failed: \(error.localizedDescription, privacy: .public)")
                self.state = .error(error.localizedDescription)
                self.appendLog(.system, error.localizedDescription)
            }
        }
    }

    // MARK: - Mode 3: Smart Auto & Autonomous Computer Use Loop

    public func runComputerUseTask(goal: String, effectiveMode: KiteMode = .computerUse, attachments: [NotchAttachment] = []) {
        stopAgentTaskOnly()
        talkBackEngine.stop()
        lastPromptGoal = goal
        inputExecutor.resetTracking()
        let focusCursor = pinnedCursorPoint ?? currentCursorNormalizedPoint()
        let initialRegion = selectedRegion
        coordLogger.info("Starting \(effectiveMode.rawValue, privacy: .public) task")

        activeTask = Task { [weak self] in
            guard let self else { return }
            var history: [String] = self.buildConversationContext()
            var previousHash: UInt64?
            var previousWindowTitle: String = ""
            var lastStepExecutedGUIInput = false
            self.isAutomationRunning = true
            self.isAutomationPaused = false
            self.stepOnceRequested = false
            self.activeAutomationStep = 0
            self.automationStepSummary = ""
            defer {
                self.isAutomationRunning = false
                self.isAutomationPaused = false
                self.stepOnceRequested = false
                self.activeAutomationStep = 0
                self.automationStepSummary = ""
            }

            do {
                self.cursorBubbleText = ""
                for step in 1...self.settings.maxAgentSteps {
                    try Task.checkCancellation()
                    await self.waitIfAutomationPaused()
                    try Task.checkCancellation()

                    self.activeAutomationStep = step
                    self.automationStepSummary = step == 1 ? "Analyzing screen…" : "Planning step \(step)…"

                    if self.inputExecutor.didUserTakeOverMouse() {
                        throw DesktopInputError.userInterrupted
                    }

                    self.state = .thinking(step == 1 ? "Thinking…" : "Step \(step)…")
                    let snapshot = try await self.screenService.captureSnapshot(
                        settings: self.settings,
                        preferredApp: self.lastExternalApp,
                        overrideCursorPoint: step == 1 ? focusCursor : nil,
                        highlightRegion: step == 1 ? initialRegion : nil
                    )
                    self.lastCaptureDisplayBounds = snapshot.displayBounds
                    try Task.checkCancellation()

                    // Post-action visual verification: detect when a prior GUI click/shortcut didn't change the screen
                    if lastStepExecutedGUIInput, let prevHash = previousHash, snapshot.perceptualHash != 0 {
                        let dist = ScreenContextService.hammingDistance(prevHash, snapshot.perceptualHash)
                        if dist <= 1 && snapshot.activeWindowTitle == previousWindowTitle {
                            let hint = "Verification note: The screen did not visibly change after the previous action—verify the exact element_id/coordinates, try clicking a different control, or scroll first."
                            history.append(hint)
                            self.appendLog(.system, "Screen unchanged after step \(step - 1); guiding retry.")
                        }
                    }
                    previousHash = snapshot.perceptualHash
                    previousWindowTitle = snapshot.activeWindowTitle
                    lastStepExecutedGUIInput = false

                    let requestStart = Date()
                    let turn = try await self.computerUseAgent.streamNextActions(
                        goal: goal,
                        mode: effectiveMode,
                        snapshot: snapshot,
                        history: history,
                        settings: self.settings,
                        memoryContext: self.activeMemoryContext(),
                        attachments: step == 1 ? attachments : [],
                        onTextUpdate: { [weak self] partial in
                            Task { @MainActor [weak self] in
                                self?.cursorBubbleText = partial
                                self?.lastAssistantMessage = partial
                                self?.upsertAssistantChatMessage(text: partial)
                            }
                        }
                    )
                    let elapsedMs = Int(Date().timeIntervalSince(requestStart) * 1000.0)
                    self.recordTurnUsage(turn.usage, latencyMs: elapsedMs)

                    try Task.checkCancellation()

                    if !turn.text.isEmpty {
                        self.lastAssistantMessage = turn.text
                        self.cursorBubbleText = turn.text
                        self.upsertAssistantChatMessage(text: turn.text)
                        self.appendLog(.gemini, turn.text)
                    }

                    // If Gemini answered directly with text and no desktop actions, we're cleanly done!
                    if turn.actions.isEmpty {
                        var replyText = turn.text
                        if replyText.isEmpty {
                            replyText = try await self.computerUseAgent.streamTextAnswerFallback(
                                goal: goal,
                                highlightedLabel: nil,
                                snapshot: snapshot,
                                settings: self.settings,
                                memoryContext: self.activeMemoryContext(),
                                attachments: step == 1 ? attachments : [],
                                onTextUpdate: { [weak self] partial in
                                    Task { @MainActor [weak self] in
                                        self?.cursorBubbleText = partial
                                        self?.lastAssistantMessage = partial
                                    }
                                }
                            )
                        }
                        if !replyText.isEmpty {
                            self.lastAssistantMessage = replyText
                            self.cursorBubbleText = replyText
                            self.upsertAssistantChatMessage(text: replyText)
                            self.appendLog(.gemini, replyText)
                        }
                        if self.settings.speakResponsesAloud && !replyText.isEmpty {
                            self.talkBackEngine.speak(replyText)
                        }
                        self.state = .summoned
                        self.scheduleBubbleAutoHide(for: replyText, isQuickActionCompletion: false)
                        self.scheduleHUDAutoHide()
                        return
                    }

                    var didExecuteDesktopAction = false
                    var focusedBoxLabel: String?
                    var focusedBoxRect: NormalizedRect?

                    // Enforce at most 1 highlight box even in Smart Auto mode
                    if let singleBox = Self.selectSingleFocusedBox(from: turn.actions, near: focusCursor),
                       case .annotateBox(let rect, let label) = singleBox.kind {
                        focusedBoxLabel = label
                        focusedBoxRect = rect
                        self.annotations = [OverlayAnnotation(kind: .box, rect: rect, label: label)]
                    }

                    for action in turn.actions {
                        try Task.checkCancellation()

                        if case .guidedTour(let stops, let summary) = action.kind {
                            self.startGuidedTour(stops, summary: summary, displayBounds: snapshot.displayBounds)
                            return
                        }

                        if case .showWalkthrough(let steps, let summary) = action.kind {
                            self.startWalkthrough(steps, summary: summary, displayBounds: snapshot.displayBounds)
                            return
                        }

                        if case .finish(let summary) = action.kind {
                            self.lastAssistantMessage = summary
                            self.cursorBubbleText = summary
                            self.upsertAssistantChatMessage(
                                text: summary,
                                highlightRect: focusedBoxRect,
                                highlightLabel: focusedBoxLabel
                            )
                            self.appendLog(.gemini, summary)
                            if self.settings.speakResponsesAloud {
                                self.talkBackEngine.speak(summary)
                            }
                            self.state = self.annotations.isEmpty ? .summoned : .guiding("Focused area")
                            self.scheduleBubbleAutoHide(for: summary, isQuickActionCompletion: didExecuteDesktopAction)
                            self.scheduleHUDAutoHide()
                            return
                        }

                        if self.isAnnotationOnly(action) {
                            continue
                        }

                        // Instant local memory / workflow tools (pure local JSON persistence, no desktop automation needed)
                        if let localResult = self.executeLocalMemoryOrWorkflowAction(action) {
                            self.appendLog(.action, localResult)
                            didExecuteDesktopAction = true
                            history.append("Executed: \(localResult)")
                            if turn.actions.count == 1 {
                                let msg = !turn.text.isEmpty ? turn.text : localResult
                                self.lastAssistantMessage = msg
                                self.cursorBubbleText = msg
                                self.upsertAssistantChatMessage(text: msg)
                                self.appendLog(.gemini, msg)
                                self.state = .summoned
                                self.scheduleBubbleAutoHide(for: msg, isQuickActionCompletion: true)
                                self.scheduleHUDAutoHide()
                                return
                            }
                            continue
                        }

                        // Safety Gate check
                        if let confirmation = SafetyGate.evaluate(action: action, context: snapshot, settings: self.settings) {
                            let approved = await self.requestUserConfirmation(confirmation)
                            if !approved {
                                self.appendLog(.system, "Blocked action: \(action.intent)")
                                history.append("User denied: \(action.intent)")
                                self.state = .summoned
                                return
                            }
                        }

                        // Re-focus the user's target external app before typing, shortcuts, or text insertion
                        switch action.kind {
                        case .typeText, .pressKey, .insertText:
                            self.reactivateExternalAppIfNeeded()
                            try await Task.sleep(nanoseconds: 140_000_000)
                        default:
                            break
                        }

                        // Glide the Kite Star to the exact target before clicking!
                        self.automationStepSummary = action.intent
                        self.state = .acting(intent: action.intent)
                        self.appendLog(.action, action.intent)

                        if let target = action.targetPoint {
                            await self.glideCompanion(to: target, duration: 0.30, displayBounds: snapshot.displayBounds)
                            self.spawnClickRipple(at: target)
                        }

                        let actionResult = try await self.inputExecutor.execute(action, displayBounds: snapshot.displayBounds)
                        didExecuteDesktopAction = true
                        switch action.kind {
                        case .click, .doubleClick, .rightClick, .drag, .typeText, .pressKey, .scroll:
                            lastStepExecutedGUIInput = true
                        default:
                            break
                        }
                        if let actionResult, !actionResult.isEmpty {
                            history.append("Executed: \(action.intent) -> \(actionResult.prefix(220))")
                        } else {
                            history.append("Executed: \(action.intent)")
                        }

                        // Instant single-shot native macOS actions complete cleanly without extra loop churn
                        switch action.kind {
                        case .openApp, .openURL, .insertText, .copyToClipboard,
                             .createNote, .createReminder, .createCalendarEvent,
                             .draftEmail, .draftMessage, .controlMedia, .browserTabs,
                             .revealInFinder, .runShortcut:
                            if turn.actions.count == 1 {
                                let msg = !turn.text.isEmpty ? turn.text : (actionResult ?? action.intent)
                                self.lastAssistantMessage = msg
                                self.cursorBubbleText = msg
                                self.upsertAssistantChatMessage(text: msg)
                                self.appendLog(.gemini, msg)
                                self.state = .summoned
                                self.scheduleBubbleAutoHide(for: msg, isQuickActionCompletion: true)
                                self.scheduleHUDAutoHide()
                                return
                            }
                        default:
                            break
                        }

                        try await Task.sleep(nanoseconds: 320_000_000)

                        // If user clicked "Next Step" while paused, re-pause cleanly before the next action!
                        if self.stepOnceRequested {
                            self.stepOnceRequested = false
                            self.isAutomationPaused = true
                        }
                    }

                    // If this turn only drew a highlight box (no desktop actions), glide the Star over to hover beside it & ensure a crisp explanation!
                    if !didExecuteDesktopAction {
                        if let rect = focusedBoxRect {
                            let perch = NormalizedPoint(
                                x: min(rect.x + rect.width + 20, 945),
                                y: min(max(rect.y + min(rect.height * 0.3, 30), 44), 920)
                            )
                            self.anchorStarAtTarget(holdSeconds: 2.6)
                            await self.glideCompanion(to: perch, duration: 0.40, displayBounds: snapshot.displayBounds)
                        }
                        if self.lastAssistantMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let fallback = try await self.computerUseAgent.streamTextAnswerFallback(
                                goal: goal,
                                highlightedLabel: focusedBoxLabel,
                                snapshot: snapshot,
                                settings: self.settings,
                                memoryContext: self.activeMemoryContext(),
                                onTextUpdate: { [weak self] partial in
                                    Task { @MainActor [weak self] in
                                        self?.cursorBubbleText = partial
                                        self?.lastAssistantMessage = partial
                                    }
                                }
                            )
                            let finalAnswer = !fallback.isEmpty ? fallback : (focusedBoxLabel ?? "Analyzed what's on your screen.")
                            self.lastAssistantMessage = finalAnswer
                            self.cursorBubbleText = finalAnswer
                            self.upsertAssistantChatMessage(
                                text: finalAnswer,
                                highlightRect: focusedBoxRect,
                                highlightLabel: focusedBoxLabel
                            )
                            self.appendLog(.gemini, finalAnswer)
                        } else if let focusedBoxRect {
                            self.upsertAssistantChatMessage(
                                text: self.lastAssistantMessage,
                                highlightRect: focusedBoxRect,
                                highlightLabel: focusedBoxLabel
                            )
                        }
                        if self.settings.speakResponsesAloud && !self.lastAssistantMessage.isEmpty {
                            self.talkBackEngine.speak(self.lastAssistantMessage)
                        }
                        self.state = self.annotations.isEmpty ? .summoned : .guiding(focusedBoxLabel ?? "Focused area")
                        self.scheduleBubbleAutoHide(for: self.lastAssistantMessage, isQuickActionCompletion: false)
                        self.scheduleHUDAutoHide()
                        return
                    }
                }

                self.appendLog(.system, "Reached max steps (\(self.settings.maxAgentSteps)).")
                self.state = .summoned
            } catch is CancellationError {
                self.state = .summoned
            } catch {
                coordLogger.error("Task failed: \(error.localizedDescription, privacy: .public)")
                self.state = .error(error.localizedDescription)
                self.appendLog(.system, error.localizedDescription)
            }
        }
    }

    // MARK: - Safety Confirmation Resolution

    public func resolveConfirmation(approved: Bool) {
        pendingConfirmation = nil
        confirmationContinuation?.resume(returning: approved)
        confirmationContinuation = nil
    }

    private func requestUserConfirmation(_ confirmation: ActionConfirmation) async -> Bool {
        pendingConfirmation = confirmation
        state = .confirming(confirmation)
        if let target = confirmation.action.targetPoint {
            await glideCompanion(to: target, duration: 0.25)
        }
        return await withCheckedContinuation { continuation in
            self.confirmationContinuation = continuation
        }
    }

    // MARK: - Gemini Live Callback Handling

    private func configureLiveCallbacks() {
        liveClient.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch event {
                case .setupComplete:
                    self.state = .listening

                case .audioChunk(let pcm24k):
                    self.audioEngine.enqueuePlaybackPCM24k(pcm24k)

                case .interrupted:
                    self.audioEngine.flushPlayback()
                    self.state = .listening

                case .inputTranscript(let text):
                    self.liveInputCaption = text
                    self.appendLog(.user, text)

                case .outputTranscript(let text):
                    self.lastAssistantMessage = text
                    self.cursorBubbleText = text
                    self.appendLog(.gemini, text)

                case .textDelta(let delta):
                    self.lastAssistantMessage = delta
                    self.cursorBubbleText = delta

                case .turnComplete:
                    if self.isLiveSessionActive {
                        self.state = .listening
                    }

                case .toolCalls(let calls):
                    await self.handleLiveToolCalls(calls)

                case .disconnected(let reason):
                    if self.isLiveSessionActive {
                        self.stopLiveSession()
                        if let reason {
                            self.state = .error("Live disconnected: \(reason)")
                        }
                    }
                }
            }
        }
    }

    private func handleLiveToolCalls(_ calls: [GeminiLiveToolCall]) async {
        var responses: [(id: String, name: String, output: [String: Any])] = []

        for call in calls {
            if call.name == "run_computer_use_task", let goal = call.args["goal"]?.stringValue {
                runComputerUseTask(goal: goal)
                responses.append((call.id, call.name, ["status": "started", "goal": goal]))
                continue
            }

            guard let action = GeminiComputerUseAgent.parseFunctionCall(name: call.name, args: call.args) else {
                responses.append((call.id, call.name, ["status": "unsupported_action"]))
                continue
            }

            if isAnnotationOnly(action) {
                await applyAnnotationOrFinish(action)
                responses.append((call.id, call.name, ["status": "annotated"]))
            } else {
                do {
                    let snapshot = try await screenService.captureSnapshot(settings: settings)
                    if let confirmation = SafetyGate.evaluate(action: action, context: snapshot, settings: settings) {
                        let approved = await requestUserConfirmation(confirmation)
                        if !approved {
                            responses.append((call.id, call.name, ["status": "denied_by_user"]))
                            continue
                        }
                    }
                    state = .acting(intent: action.intent)
                    if let target = action.targetPoint {
                        await glideCompanion(to: target, duration: 0.28)
                        spawnClickRipple(at: target)
                    }
                    try await inputExecutor.execute(action, displayBounds: snapshot.displayBounds)
                    responses.append((call.id, call.name, ["status": "executed", "intent": action.intent]))
                } catch {
                    responses.append((call.id, call.name, ["status": "error", "message": error.localizedDescription]))
                }
            }
        }

        try? await liveClient.sendToolResponses(responses)
        if isLiveSessionActive {
            state = .listening
        }
    }

    // MARK: - Companion Flight & Visual Annotations (Monotonic 120fps Quintic Easing)

    public func glideCompanion(
        to target: NormalizedPoint,
        duration: Double = 0.42,
        displayBounds: CGRect? = nil
    ) async {
        returnGlideTask?.cancel()
        returnGlideTask = nil
        isReturningToCursor = false
        isAutopilotGliding = true
        defer { isAutopilotGliding = false }

        let startScreen = currentStarScreenPointCache
        guard let endScreen = screenPoint(for: target, displayBounds: displayBounds) else {
            companionPosition = target
            return
        }

        let startNorm = companionPosition
        let dist = hypot(endScreen.x - startScreen.x, endScreen.y - startScreen.y)
        let clampedDuration = max(0.20, duration)
        let startTime = ProcessInfo.processInfo.systemUptime
        // Proportional gentle arc (like a kite catching a breeze) without over-shooting short hops
        let arcHeight = min(28.0, max(6.0, dist * 0.08))

        while !Task.isCancelled {
            let elapsed = ProcessInfo.processInfo.systemUptime - startTime
            let rawT = min(max(elapsed / clampedDuration, 0), 1)
            // Silky quintic ease-in-out
            let eased: Double = rawT < 0.5
                ? 16.0 * pow(rawT, 5.0)
                : 1.0 - pow(-2.0 * rawT + 2.0, 5.0) / 2.0

            let arc = sin(rawT * .pi) * arcHeight
            let screenPt = NSPoint(
                x: startScreen.x + (endScreen.x - startScreen.x) * eased,
                y: startScreen.y + (endScreen.y - startScreen.y) * eased + arc
            )
            currentStarScreenPointCache = screenPt
            companionPosition = NormalizedPoint(
                x: startNorm.x + (target.x - startNorm.x) * eased,
                y: startNorm.y + (target.y - startNorm.y) * eased
            )
            onStarScreenPointChanged?(screenPt)

            if rawT >= 1.0 { break }
            try? await Task.sleep(nanoseconds: 8_000_000) // ~120fps ProMotion smoothness
        }
        companionPosition = target
        currentStarScreenPointCache = endScreen
        onStarScreenPointChanged?(endScreen)
    }

    // MARK: - Zero-Lag Event-Driven Cursor Tracking & Notch Hover

    public func currentStarScreenPoint() -> NSPoint {
        let loc = NSEvent.mouseLocation
        return NSPoint(x: loc.x + 22, y: loc.y + 14)
    }

    private func installEventDrivenMouseMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleRawMouseMoved()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleRawMouseMoved()
            }
            return event
        }
        // Native macOS notch behavior: clicking outside into another app cleanly tucks the unpinned notch away
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleGlobalMouseClickOutsideNotch()
            }
        }
    }

    private func handleGlobalMouseClickOutsideNotch() {
        guard notchPresentation != .hidden, !isNotchPinned, !isSelectingRegion else { return }
        if isDictating || isLiveSessionActive || isAutomationRunning || isGuidedTourActive || pendingConfirmation != nil {
            return
        }
        if case .thinking = state { return }
        if case .acting = state { return }
        let loc = NSEvent.mouseLocation
        if let hudRect = hudScreenRectProvider?(), hudRect.insetBy(dx: -8, dy: -8).contains(loc) {
            return
        }
        // Gently tuck the notch back into the bezel when user clicks back into another app
        if notchPresentation == .peeking {
            retractNotchFromPeek()
        } else {
            dismiss()
        }
    }

    /// Runs synchronously on the main thread directly from macOS mouse hardware events:
    /// - Zero `Task` heap allocation
    /// - Zero `@Published` mutations / SwiftUI redraws
    /// - Zero background timer coalescing / App Nap lag over browsers
    private func handleRawMouseMoved() {
        let loc = NSEvent.mouseLocation

        // Dynamic Island Notch Hover-Open & Auto-Hide-On-Leave (single hardware-coordinate source of truth = zero flicker!)
        if !isSelectingRegion {
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(loc, $0.frame, false) }) ?? NSScreen.main {
                let hasNotch = screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil
                let inNotch = Self.isPointInNotchHotZone(
                    loc,
                    screenFrame: screen.frame,
                    visibleFrame: screen.visibleFrame,
                    hasPhysicalNotch: hasNotch
                )
                let overOpenPanel: Bool = {
                    guard notchPresentation != .hidden, let rect = hudScreenRectProvider?() else { return false }
                    // Generous 12pt edge cushion prevents flicker when grazing the glass border
                    return rect.insetBy(dx: -12, dy: -12).contains(loc)
                }()
                isCursorInNotchZone = inNotch || overOpenPanel

                if settings.enableNotchHoverPeek && inNotch && notchPresentation == .hidden {
                    notchHoverLeaveTask?.cancel()
                    notchHoverLeaveTask = nil
                    let isDraggingFile = (NSEvent.pressedMouseButtons & 1) != 0
                    let openDelayNs: UInt64 = isDraggingFile ? 35_000_000 : 85_000_000
                    if notchHoverEnterTask == nil {
                        notchHoverEnterTask = Task { [weak self] in
                            try? await Task.sleep(nanoseconds: openDelayNs)
                            guard !Task.isCancelled, let self else { return }
                            self.notchHoverEnterTask = nil
                            if self.isCursorInNotchZone && self.notchPresentation == .hidden {
                                self.peekNotch()
                            }
                        }
                    }
                } else if isCursorInNotchZone {
                    notchHoverLeaveTask?.cancel()
                    notchHoverLeaveTask = nil
                } else {
                    notchHoverEnterTask?.cancel()
                    notchHoverEnterTask = nil
                    // Ignore stray mouse events during the first 220ms right after opening/activating
                    let settled = Date().timeIntervalSince(notchOpenedAt) >= 0.22
                    if settled && settings.autoHideOnHoverLeave && notchPresentation != .hidden && !isNotchPinned {
                        schedulePeekRetract()
                    }
                }
            }
        }

        guard isStarVisible,
              settings.followCursorWhenActive,
              !isAutopilotGliding,
              !isReturningToCursor,
              !isGuidedTourActive,
              !isSelectingRegion else {
            return
        }

        // Keep Star perched by the target while actively automating clicks
        if case .acting = state { return }

        // While anchored beside a highlighted spot, ALWAYS stay anchored during the protected hold duration
        // (~2.6s), and afterwards smoothly glide back to the live cursor instead of abruptly jumping!
        if isStarAnchoredToTarget {
            if Date() < anchorHoldUntil {
                return
            }
            if let start = anchorStartMouseLocation {
                let moved = hypot(loc.x - start.x, loc.y - start.y)
                if moved < 160 {
                    return
                }
            }
            smoothReturnStarToCursor(duration: 0.38)
            return
        }

        // Update `pinnedCursorPoint` (plain non-@Published) whenever outside the Top-Notch HUD
        let isOverHUD = hudScreenRectProvider?()?.contains(loc) ?? false
        if !isOverHUD, let cursor = normalizedPoint(for: loc) {
            pinnedCursorPoint = cursor
            companionPosition = NormalizedPoint(
                x: min(max(cursor.x + 19, 28), 972),
                y: min(max(cursor.y - 15, 28), 972)
            )
        }

        // Move tiny floating starWindow instantaneously via GPU WindowServer setFrameOrigin
        let starPt = NSPoint(x: loc.x + 22, y: loc.y + 14)
        currentStarScreenPointCache = starPt
        onStarScreenPointChanged?(starPt)
    }

    public func spawnClickRipple(at point: NormalizedPoint) {
        let ripple = OverlayAnnotation(
            kind: .clickRipple,
            startPoint: point,
            accentHex: "#4285F4",
            duration: 0.75
        )
        annotations.append(ripple)
    }

    private func isAnnotationOnly(_ action: DesktopAction) -> Bool {
        switch action.kind {
        case .annotateBox, .annotateArrow, .clearAnnotations, .finish:
            return true
        default:
            return false
        }
    }

    private func applyAnnotationOrFinish(_ action: DesktopAction) async {
        switch action.kind {
        case .annotateBox(let rect, let label):
            annotations.append(OverlayAnnotation(kind: .box, rect: rect, label: label))
            let perch = NormalizedPoint(x: min(rect.x + rect.width + 24, 950), y: max(rect.y - 16, 40))
            await glideCompanion(to: perch, duration: 0.34)
            state = .guiding(label ?? action.intent)

        case .annotateArrow(let from, let to, let label):
            annotations.append(OverlayAnnotation(kind: .arrow, startPoint: from, endPoint: to, label: label))
            await glideCompanion(to: from, duration: 0.34)
            state = .guiding(label ?? action.intent)

        case .clearAnnotations:
            annotations.removeAll()

        case .finish(let summary):
            lastAssistantMessage = summary
            appendLog(.gemini, summary)

        default:
            break
        }
    }

    // MARK: - Helpers

    private func stopAgentTaskOnly() {
        activeTask?.cancel()
        activeTask = nil
        if let continuation = confirmationContinuation {
            continuation.resume(returning: false)
            confirmationContinuation = nil
        }
        if let paused = pauseContinuation {
            paused.resume()
            pauseContinuation = nil
        }
        isAutomationRunning = false
        isAutomationPaused = false
        stepOnceRequested = false
        activeAutomationStep = 0
        automationStepSummary = ""
        pendingConfirmation = nil
    }

    private func stopAllActivity() {
        stopAgentTaskOnly()
        stopLiveSession()
    }

    private func appendLog(_ role: ActivityEntry.Role, _ text: String) {
        activityLog.append(ActivityEntry(role: role, text: text, timestamp: Date()))
        if activityLog.count > 80 {
            activityLog.removeFirst(activityLog.count - 80)
        }
    }

    private func persistSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
        syncClipboardMonitoring()
    }

    private func syncClipboardMonitoring() {
        guard !Self.isRunningTests else {
            return
        }
        if settings.enableClipboardHistory {
            clipboardService.startMonitoring { [weak self] in
                self?.settings.redactedBundleIDs ?? []
            }
        } else {
            clipboardService.stopMonitoring()
        }
    }

    private func currentCursorNormalizedPoint() -> NormalizedPoint? {
        normalizedPoint(for: NSEvent.mouseLocation)
    }

    private func normalizedPoint(for loc: NSPoint) -> NormalizedPoint? {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(loc, $0.frame, false) }) ?? NSScreen.main
        guard let screen else { return nil }
        let frame = screen.frame
        guard frame.width > 0, frame.height > 0 else { return nil }
        let nx = Double((loc.x - frame.origin.x) / frame.width) * 1000.0
        // Flip Y from AppKit bottom-left to top-left normalized
        let ny = Double(1.0 - ((loc.y - frame.origin.y) / frame.height)) * 1000.0
        return NormalizedPoint(x: nx, y: ny)
    }

    private func screenPoint(for norm: NormalizedPoint, displayBounds: CGRect? = nil) -> NSPoint? {
        let frame: CGRect
        if let displayBounds, displayBounds.width > 0, displayBounds.height > 0 {
            // Convert CoreGraphics top-left displayBounds into AppKit bottom-left screen frame if matching an NSScreen
            let primaryHeight = NSScreen.screens.first?.frame.height ?? displayBounds.height
            let appKitOriginY = primaryHeight - displayBounds.maxY
            frame = CGRect(x: displayBounds.origin.x, y: appKitOriginY, width: displayBounds.width, height: displayBounds.height)
        } else {
            let loc = NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { NSMouseInRect(loc, $0.frame, false) }) ?? NSScreen.main
            guard let screen else { return nil }
            frame = screen.frame
        }
        let x = frame.origin.x + CGFloat(norm.x / 1000.0) * frame.width
        let y = frame.origin.y + CGFloat(1.0 - norm.y / 1000.0) * frame.height
        return NSPoint(x: x, y: y)
    }

    private func observeActiveExternalApp() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let current = NSWorkspace.shared.frontmostApplication, current.processIdentifier != ownPID {
            lastExternalApp = current
            activeTargetAppName = current.localizedName ?? ""
            activeTargetBundleID = current.bundleIdentifier ?? ""
            applyAppModeRuleIfMatched(appName: activeTargetAppName, bundleID: activeTargetBundleID)
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    self.lastExternalApp = app
                    self.activeTargetAppName = app.localizedName ?? ""
                    self.activeTargetBundleID = app.bundleIdentifier ?? ""
                    self.applyAppModeRuleIfMatched(
                        appName: self.activeTargetAppName,
                        bundleID: self.activeTargetBundleID
                    )
                }
            }
        }
    }

    private func reactivateExternalAppIfNeeded() {
        guard let app = lastExternalApp, !app.isTerminated else { return }
        app.activate(options: [])
    }

    private func restoreExternalAppFocusIfKiteFrontmost() {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier else {
            return
        }
        reactivateExternalAppIfNeeded()
    }

    /// Runs a lightweight cleanup timer ONLY while temporary annotations (e.g. click ripples) exist.
    /// When empty, invalidates completely for 0% idle CPU.
    private func syncAnnotationCleanupTimer() {
        let hasExpiring = annotations.contains { $0.duration != nil }
        if !hasExpiring {
            trailCleanupTimer?.invalidate()
            trailCleanupTimer = nil
            return
        }
        guard trailCleanupTimer == nil else { return }
        trailCleanupTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Date()
                if self.annotations.contains(where: { ann in
                    guard let dur = ann.duration else { return false }
                    return now.timeIntervalSince(ann.createdAt) > dur
                }) {
                    self.annotations.removeAll { ann in
                        guard let dur = ann.duration else { return false }
                        return now.timeIntervalSince(ann.createdAt) > dur
                    }
                }
                if !self.annotations.contains(where: { $0.duration != nil }) {
                    self.trailCleanupTimer?.invalidate()
                    self.trailCleanupTimer = nil
                }
            }
        }
    }
}
