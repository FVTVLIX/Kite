import Foundation
import CoreGraphics
import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

// MARK: - Companion State

public enum CompanionState: Equatable, Sendable {
    case dormant
    case summoned
    case listening
    case thinking(String)
    case acting(intent: String)
    case guiding(String)
    case confirming(ActionConfirmation)
    case error(String)

    public var statusLabel: String {
        switch self {
        case .dormant:
            return "Ready"
        case .summoned:
            return "Kite ready"
        case .listening:
            return "Listening…"
        case .thinking(let detail):
            return detail.isEmpty ? "Thinking…" : detail
        case .acting(let intent):
            return intent
        case .guiding(let note):
            return note
        case .confirming(let confirmation):
            return "Confirm: \(confirmation.summary)"
        case .error(let message):
            return message
        }
    }

    public var isActive: Bool {
        if case .dormant = self { return false }
        return true
    }
}

// MARK: - Dynamic Top-Notch Presentation State

public enum NotchPresentation: String, Equatable, Sendable {
    case hidden
    case peeking
    case expanded
}

public enum NotchLiveActivity: Equatable, Sendable {
    case listening
    case thinking(String)
    case acting(step: Int, intent: String)
    case tour(index: Int, total: Int, title: String)
    case speaking
    case timer(remaining: String, label: String)
    case playing(title: String, artist: String)
}

public enum NotchGlassStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case liquidClear = "Liquid Clear"
    case liquidGlass = "Liquid Glass"
    case obsidian = "Obsidian"
    case aurora = "Aurora"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .liquidClear: return "Clear"
        case .liquidGlass: return "Glass"
        case .obsidian: return "Obsidian"
        case .aurora: return "Aurora"
        }
    }

    public var systemImage: String {
        switch self {
        case .liquidClear: return "drop"
        case .liquidGlass: return "sparkles.rectangle.stack"
        case .obsidian: return "moon.fill"
        case .aurora: return "rainbow"
        }
    }
}

public enum NotchTintPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case adaptive = "Adaptive"
    case blue = "Blue"
    case purple = "Iris"
    case green = "Emerald"
    case rose = "Rose"
    case amber = "Amber"

    public var id: String { rawValue }
}

public enum NotchTab: String, CaseIterable, Identifiable, Sendable {
    case chat = "Chat"
    case tray = "Tray"
    case media = "Media"
    case studio = "Style"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .tray: return "tray.full"
        case .media: return "music.note"
        case .studio: return "slider.horizontal.3"
        }
    }
}

public enum ClipboardAIAction: String, CaseIterable, Identifiable, Sendable {
    case rewrite = "Rewrite"
    case summarize = "Summarize"
    case explain = "Explain"
    case fixGrammar = "Fix"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .rewrite: return "wand.and.stars"
        case .summarize: return "text.alignleft"
        case .explain: return "lightbulb"
        case .fixGrammar: return "checkmark.circle"
        }
    }

    public var prompt: String {
        switch self {
        case .rewrite:
            return "Rewrite the attached clipboard content clearly and concisely while preserving its meaning."
        case .summarize:
            return "Summarize the key points of the attached clipboard content concisely."
        case .explain:
            return "Explain what the attached clipboard content means in plain language."
        case .fixGrammar:
            return "Fix grammar, spelling, and clarity in the attached clipboard content and return the polished version."
        }
    }
}

public enum NotchSizePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact = "Compact"
    case standard = "Standard"
    case wide = "Wide"

    public var id: String { rawValue }

    /// Widths sized generously around the physical MacBook camera cutout (~220pt) so left & right wings stay spacious.
    public var cardWidth: CGFloat {
        switch self {
        case .compact: return 464
        case .standard: return 520
        case .wide: return 596
        }
    }

    public var panelWidth: CGFloat {
        cardWidth + 72
    }

    public var maxChatHeight: CGFloat {
        switch self {
        case .compact: return 420
        case .standard: return 496
        case .wide: return 566
        }
    }
}

public enum NotchAnimationStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case bouncy = "Bouncy"
    case smooth = "Smooth"
    case snappy = "Snappy"

    public var id: String { rawValue }
}

// MARK: - Interaction Modes

public enum KiteMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto = "Smart Auto"
    case guide = "Ask & Highlight"
    case computerUse = "Automate"
    case liveVoice = "Live Voice"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .auto:
            return "Answers questions, writes/inserts text, opens apps & automates automatically"
        case .guide:
            return "Focused screen context & single-area highlight without clicking"
        case .computerUse:
            return "Multi-step desktop automation with safety confirmations"
        case .liveVoice:
            return "Continuous two-way voice + screen stream via Gemini Live API"
        }
    }

    public var systemImage: String {
        switch self {
        case .auto: return "sparkles"
        case .guide: return "eye"
        case .computerUse: return "cursorarrow.click.2"
        case .liveVoice: return "waveform"
        }
    }
}

// MARK: - Google Authentication Mode

public enum GoogleAuthMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case apiKey = "Gemini API Key (AI Studio)"
    case vertexOAuth = "Google Cloud / Vertex AI (OAuth)"

    public var id: String { rawValue }
}

public enum ComputerUseAPIMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case structuredTools = "Gemini Function Tools (Recommended)"
    case nativeComputerUse = "Native computer_use Tool"

    public var id: String { rawValue }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var authMode: GoogleAuthMode = .apiKey
    public var vertexProjectID: String = ""
    public var vertexLocation: String = "us-central1"

    public var liveModel: String = "gemini-live-1"
    public var actionModel: String = "gemini-2.5-flash"
    public var computerUseAPIMode: ComputerUseAPIMode = .structuredTools
    public var voiceName: String = "Aoede"

    public var defaultMode: KiteMode = .auto
    public var maxAgentSteps: Int = 15
    public var requireConfirmationForSensitiveActions: Bool = true
    public var blackoutSensitiveApps: Bool = true
    public var liveFramesPerSecond: Double = 1.0

    // Cursor Companion & Top Notch HUD settings
    public var showFloatingLauncherButton: Bool = false
    public var followCursorWhenActive: Bool = true
    public var showCursorSpeechBubble: Bool = true
    public var summonHUDNearCursor: Bool = false
    public var enableNotchHoverPeek: Bool = true
    public var autoHideOnHoverLeave: Bool = true
    public var speakResponsesAloud: Bool = false
    public var hudAutoHideSeconds: Double = 0.0
    public var bubbleAutoHideSeconds: Double = 6.0
    public var starSize: Double = 24.0
    public var bubbleColorSpeed: Double = 1.0
    public var notchGlassStyle: NotchGlassStyle = .liquidGlass
    public var notchTint: NotchTintPreset = .adaptive
    public var notchSize: NotchSizePreset = .standard
    public var notchAnimationStyle: NotchAnimationStyle = .bouncy
    public var enableNotchHaptics: Bool = true
    public var enableLiveNotchActivity: Bool = true
    public var enableClipboardHistory: Bool = true
    public var enableLocalMemory: Bool = true
    public var hotkeys: AppHotkeySettings = AppHotkeySettings()
    public var appModeRules: [AppModeRule] = []
    public var hasCompletedOnboarding: Bool = false

    public var redactedBundleIDs: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "com.dashlane.Dashlane",
        "org.keepassxc.keepassxc"
    ]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        authMode = try c.decodeIfPresent(GoogleAuthMode.self, forKey: .authMode) ?? defaults.authMode
        vertexProjectID = try c.decodeIfPresent(String.self, forKey: .vertexProjectID) ?? defaults.vertexProjectID
        vertexLocation = try c.decodeIfPresent(String.self, forKey: .vertexLocation) ?? defaults.vertexLocation
        liveModel = try c.decodeIfPresent(String.self, forKey: .liveModel) ?? defaults.liveModel
        actionModel = try c.decodeIfPresent(String.self, forKey: .actionModel) ?? defaults.actionModel
        computerUseAPIMode = try c.decodeIfPresent(ComputerUseAPIMode.self, forKey: .computerUseAPIMode) ?? defaults.computerUseAPIMode
        voiceName = try c.decodeIfPresent(String.self, forKey: .voiceName) ?? defaults.voiceName
        defaultMode = (try? c.decodeIfPresent(KiteMode.self, forKey: .defaultMode)) ?? defaults.defaultMode
        maxAgentSteps = try c.decodeIfPresent(Int.self, forKey: .maxAgentSteps) ?? defaults.maxAgentSteps
        requireConfirmationForSensitiveActions = try c.decodeIfPresent(Bool.self, forKey: .requireConfirmationForSensitiveActions) ?? defaults.requireConfirmationForSensitiveActions
        blackoutSensitiveApps = try c.decodeIfPresent(Bool.self, forKey: .blackoutSensitiveApps) ?? defaults.blackoutSensitiveApps
        liveFramesPerSecond = try c.decodeIfPresent(Double.self, forKey: .liveFramesPerSecond) ?? defaults.liveFramesPerSecond
        showFloatingLauncherButton = try c.decodeIfPresent(Bool.self, forKey: .showFloatingLauncherButton) ?? defaults.showFloatingLauncherButton
        followCursorWhenActive = try c.decodeIfPresent(Bool.self, forKey: .followCursorWhenActive) ?? defaults.followCursorWhenActive
        showCursorSpeechBubble = try c.decodeIfPresent(Bool.self, forKey: .showCursorSpeechBubble) ?? defaults.showCursorSpeechBubble
        summonHUDNearCursor = try c.decodeIfPresent(Bool.self, forKey: .summonHUDNearCursor) ?? defaults.summonHUDNearCursor
        enableNotchHoverPeek = try c.decodeIfPresent(Bool.self, forKey: .enableNotchHoverPeek) ?? defaults.enableNotchHoverPeek
        autoHideOnHoverLeave = try c.decodeIfPresent(Bool.self, forKey: .autoHideOnHoverLeave) ?? defaults.autoHideOnHoverLeave
        speakResponsesAloud = try c.decodeIfPresent(Bool.self, forKey: .speakResponsesAloud) ?? defaults.speakResponsesAloud
        hudAutoHideSeconds = try c.decodeIfPresent(Double.self, forKey: .hudAutoHideSeconds) ?? defaults.hudAutoHideSeconds
        bubbleAutoHideSeconds = try c.decodeIfPresent(Double.self, forKey: .bubbleAutoHideSeconds) ?? defaults.bubbleAutoHideSeconds
        starSize = try c.decodeIfPresent(Double.self, forKey: .starSize) ?? defaults.starSize
        bubbleColorSpeed = try c.decodeIfPresent(Double.self, forKey: .bubbleColorSpeed) ?? defaults.bubbleColorSpeed
        notchGlassStyle = (try? c.decodeIfPresent(NotchGlassStyle.self, forKey: .notchGlassStyle)) ?? defaults.notchGlassStyle
        notchTint = (try? c.decodeIfPresent(NotchTintPreset.self, forKey: .notchTint)) ?? defaults.notchTint
        notchSize = (try? c.decodeIfPresent(NotchSizePreset.self, forKey: .notchSize)) ?? defaults.notchSize
        notchAnimationStyle = (try? c.decodeIfPresent(NotchAnimationStyle.self, forKey: .notchAnimationStyle)) ?? defaults.notchAnimationStyle
        enableNotchHaptics = try c.decodeIfPresent(Bool.self, forKey: .enableNotchHaptics) ?? defaults.enableNotchHaptics
        enableLiveNotchActivity = try c.decodeIfPresent(Bool.self, forKey: .enableLiveNotchActivity) ?? defaults.enableLiveNotchActivity
        enableClipboardHistory = try c.decodeIfPresent(Bool.self, forKey: .enableClipboardHistory) ?? defaults.enableClipboardHistory
        enableLocalMemory = try c.decodeIfPresent(Bool.self, forKey: .enableLocalMemory) ?? defaults.enableLocalMemory
        hotkeys = (try? c.decodeIfPresent(AppHotkeySettings.self, forKey: .hotkeys)) ?? defaults.hotkeys
        appModeRules = (try? c.decodeIfPresent([AppModeRule].self, forKey: .appModeRules)) ?? defaults.appModeRules
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? defaults.hasCompletedOnboarding
        redactedBundleIDs = try c.decodeIfPresent([String].self, forKey: .redactedBundleIDs) ?? defaults.redactedBundleIDs
    }

    public static let availableVoices = ["Aoede", "Puck", "Kore", "Charon", "Fenrir", "Zephyr"]
    public static let suggestedLiveModels = [
        "gemini-live-1",
        "gemini-live-duplex-1",
        "gemini-2.5-flash-native-audio-preview-09-2025"
    ]
    public static let suggestedActionModels = [
        "gemini-2.5-flash",
        "gemini-2.5-pro",
        "gemini-2.5-computer-use-preview-10-2025",
        "gemini-4-hydrogen"
    ]
}

// MARK: - Normalized Coordinates (0...1000)

public struct NormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double // 0...1000 (left -> right)
    public var y: Double // 0...1000 (top -> bottom)

    public init(x: Double, y: Double) {
        self.x = min(max(x, 0), 1000)
        self.y = min(max(y, 0), 1000)
    }
}

public struct NormalizedRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = min(max(x, 0), 1000)
        self.y = min(max(y, 0), 1000)
        self.width = min(max(width, 0), 1000 - self.x)
        self.height = min(max(height, 0), 1000 - self.y)
    }

    public init(ymin: Double, xmin: Double, ymax: Double, xmax: Double) {
        let top = min(ymin, ymax)
        let bottom = max(ymin, ymax)
        let left = min(xmin, xmax)
        let right = max(xmin, xmax)
        self.init(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
    }

    /// Initializes from Gemini's native 0..1000 `[ymin, xmin, ymax, xmax]` bounding box array.
    public init?(box2D: [Double]) {
        guard box2D.count == 4 else { return nil }
        self.init(ymin: box2D[0], xmin: box2D[1], ymax: box2D[2], xmax: box2D[3])
    }

    public var box2D: [Int] {
        [
            Int(y.rounded()),
            Int(x.rounded()),
            Int((y + height).rounded()),
            Int((x + width).rounded())
        ]
    }

    public var center: NormalizedPoint {
        NormalizedPoint(x: x + width / 2.0, y: y + height / 2.0)
    }
}

// MARK: - On-Screen Annotations

public enum AnnotationKind: String, Codable, Equatable, Sendable {
    case box
    case circle
    case arrow
    case badge
    case clickRipple
}

public struct OverlayAnnotation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: AnnotationKind
    public let rect: NormalizedRect?
    public let startPoint: NormalizedPoint?
    public let endPoint: NormalizedPoint?
    public let label: String?
    public let accentHex: String
    public let createdAt: Date
    public let duration: TimeInterval? // nil = persistent until cleared

    public init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        rect: NormalizedRect? = nil,
        startPoint: NormalizedPoint? = nil,
        endPoint: NormalizedPoint? = nil,
        label: String? = nil,
        accentHex: String = "#4285F4",
        createdAt: Date = Date(),
        duration: TimeInterval? = nil
    ) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.label = label
        self.accentHex = accentHex
        self.createdAt = createdAt
        self.duration = duration
    }
}

// MARK: - Desktop Actions & Safety Confirmation

public struct WalkthroughStep: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let stepNumber: Int
    public let title: String
    public let detail: String
    public let rect: NormalizedRect?
    public let arrowFrom: NormalizedPoint?
    public let arrowTo: NormalizedPoint?

    public init(
        id: UUID = UUID(),
        stepNumber: Int,
        title: String,
        detail: String,
        rect: NormalizedRect? = nil,
        arrowFrom: NormalizedPoint? = nil,
        arrowTo: NormalizedPoint? = nil
    ) {
        self.id = id
        self.stepNumber = stepNumber
        self.title = title
        self.detail = detail
        self.rect = rect
        self.arrowFrom = arrowFrom
        self.arrowTo = arrowTo
    }

    public var focusPoint: NormalizedPoint? {
        if let rect { return rect.center }
        if let arrowTo { return arrowTo }
        return arrowFrom
    }
}

public struct GuidedTourStop: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let callout: String
    public let point: NormalizedPoint
    public let rect: NormalizedRect?

    public init(
        id: UUID = UUID(),
        title: String,
        callout: String,
        point: NormalizedPoint,
        rect: NormalizedRect? = nil
    ) {
        self.id = id
        self.title = title
        self.callout = callout
        self.point = point
        self.rect = rect
    }

    /// Natural reading dwell duration (~3.0s to 5.8s) scaled by callout word count.
    public var dwellSeconds: Double {
        let words = callout.split(separator: " ").count
        return min(5.8, max(3.0, Double(words) * 0.20 + 2.0))
    }
}

public enum DesktopActionKind: Equatable, Sendable {
    case click(point: NormalizedPoint)
    case doubleClick(point: NormalizedPoint)
    case rightClick(point: NormalizedPoint)
    case move(point: NormalizedPoint)
    case drag(from: NormalizedPoint, to: NormalizedPoint)
    case typeText(text: String, pressEnter: Bool)
    case pressKey(keys: [String])
    case scroll(point: NormalizedPoint, deltaX: Int, deltaY: Int)
    case openApp(name: String)
    case openURL(url: String)
    case insertText(text: String)
    case copyToClipboard(text: String)
    case createNote(title: String, body: String, folder: String?)
    case createReminder(title: String, notes: String?, listName: String?)
    case createCalendarEvent(title: String, startISO: String, endISO: String?, notes: String?)
    case draftEmail(to: String, subject: String, body: String)
    case revealInFinder(path: String)
    case runShortcut(name: String, input: String?)
    case controlMedia(command: String, app: String?)
    case draftMessage(recipient: String, body: String)
    case browserTabs(action: String, url: String?)
    case saveMemory(content: String, category: String)
    case forgetMemory(query: String)
    case saveWorkflow(name: String, trigger: String, instructions: String, mode: KiteMode)
    case showWalkthrough(steps: [WalkthroughStep], summary: String)
    case guidedTour(stops: [GuidedTourStop], summary: String)
    case wait(seconds: Double)
    case annotateBox(rect: NormalizedRect, label: String?)
    case annotateArrow(from: NormalizedPoint, to: NormalizedPoint, label: String?)
    case clearAnnotations
    case finish(summary: String)
}

public struct DesktopAction: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: DesktopActionKind
    public let intent: String

    public init(id: UUID = UUID(), kind: DesktopActionKind, intent: String) {
        self.id = id
        self.kind = kind
        self.intent = intent
    }

    public var targetPoint: NormalizedPoint? {
        switch kind {
        case .click(let p), .doubleClick(let p), .rightClick(let p), .move(let p), .scroll(let p, _, _):
            return p
        case .drag(_, let to):
            return to
        case .annotateBox(let rect, _):
            return rect.center
        case .annotateArrow(_, let to, _):
            return to
        case .showWalkthrough(let steps, _):
            return steps.first?.focusPoint
        case .guidedTour(let stops, _):
            return stops.first?.point
        case .typeText, .pressKey, .openApp, .openURL, .insertText, .copyToClipboard,
             .createNote, .createReminder, .createCalendarEvent, .draftEmail, .revealInFinder, .runShortcut,
             .controlMedia, .draftMessage, .browserTabs,
             .saveMemory, .forgetMemory, .saveWorkflow,
             .wait, .clearAnnotations, .finish:
            return nil
        }
    }
}

public struct ActionConfirmation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let action: DesktopAction
    public let reason: String
    public let summary: String

    public init(id: UUID = UUID(), action: DesktopAction, reason: String, summary: String) {
        self.id = id
        self.action = action
        self.reason = reason
        self.summary = summary
    }
}

// MARK: - Active Desktop Context

public struct ScreenContextSnapshot: Sendable {
    public let jpegData: Data
    public let displayBounds: CGRect
    public let scaleFactor: CGFloat
    public let activeAppName: String
    public let activeAppBundleID: String
    public let activeWindowTitle: String
    public let activeBrowserURL: String
    public let focusedElementSummary: String
    public let selectedText: String
    public let cursorPoint: NormalizedPoint?
    public let croppedRegionRect: NormalizedRect?
    public let uiElements: [AccessibleUIElement]
    public let elementUnderCursor: AccessibleUIElement?
    public let redactedWindowCount: Int
    public let perceptualHash: UInt64
    public let capturedAt: Date

    public init(
        jpegData: Data,
        displayBounds: CGRect,
        scaleFactor: CGFloat,
        activeAppName: String,
        activeAppBundleID: String,
        activeWindowTitle: String,
        activeBrowserURL: String = "",
        focusedElementSummary: String,
        selectedText: String = "",
        cursorPoint: NormalizedPoint? = nil,
        croppedRegionRect: NormalizedRect? = nil,
        uiElements: [AccessibleUIElement] = [],
        elementUnderCursor: AccessibleUIElement? = nil,
        redactedWindowCount: Int,
        perceptualHash: UInt64 = 0,
        capturedAt: Date = Date()
    ) {
        self.jpegData = jpegData
        self.displayBounds = displayBounds
        self.scaleFactor = scaleFactor
        self.activeAppName = activeAppName
        self.activeAppBundleID = activeAppBundleID
        self.activeWindowTitle = activeWindowTitle
        self.activeBrowserURL = activeBrowserURL
        self.focusedElementSummary = focusedElementSummary
        self.selectedText = selectedText
        self.cursorPoint = cursorPoint
        self.croppedRegionRect = croppedRegionRect
        self.uiElements = uiElements
        self.elementUnderCursor = elementUnderCursor
        self.redactedWindowCount = redactedWindowCount
        self.perceptualHash = perceptualHash
        self.capturedAt = capturedAt
    }

    public var metadataPromptBlock: String {
        var lines: [String] = [
            "[Desktop Context]",
            "Active App: \(activeAppName) (\(activeAppBundleID))",
            "Window Title: \(activeWindowTitle.isEmpty ? "Unknown" : activeWindowTitle)",
            "Focused UI Element: \(focusedElementSummary.isEmpty ? "None" : focusedElementSummary)",
            "Display Logical Size: \(Int(displayBounds.width))x\(Int(displayBounds.height)) (coordinates normalized 0..1000, top-left origin)"
        ]
        if !activeBrowserURL.isEmpty {
            lines.append("Active Browser URL: \(activeBrowserURL)")
        }
        if let cursorPoint {
            lines.append("User Cursor Position (pointing here): x=\(Int(cursorPoint.x.rounded())), y=\(Int(cursorPoint.y.rounded()))")
        }
        if let crop = croppedRegionRect {
            lines.append("User Selected Screen Region (normalized box): x=\(Int(crop.x.rounded())), y=\(Int(crop.y.rounded())), width=\(Int(crop.width.rounded())), height=\(Int(crop.height.rounded()))")
        }
        if !selectedText.isEmpty {
            lines.append("Selected Text in Active App: \"\(selectedText.prefix(500))\"")
        }
        let axSection = AccessibilityTreeService.formatPromptSection(
            elements: uiElements,
            elementUnderCursor: elementUnderCursor
        )
        if !axSection.isEmpty {
            lines.append(axSection)
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Notch Drag-and-Drop Attachments

public struct NotchAttachment: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case image
        case pdf
        case text
        case other
    }

    public static let maxInlineBytes = 6 * 1024 * 1024
    public static let maxTextChars = 24_000

    private static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "json", "csv", "tsv", "log",
        "swift", "py", "js", "jsx", "ts", "tsx", "mjs", "cjs",
        "html", "htm", "css", "scss", "xml", "svg",
        "sh", "zsh", "bash", "yaml", "yml", "toml", "ini", "cfg",
        "c", "h", "cpp", "hpp", "m", "mm", "rs", "go", "java", "kt", "rb", "php", "sql"
    ]

    public let id: UUID
    public let name: String
    public let mimeType: String
    public let kind: Kind
    public let inlineData: Data?
    public let textContent: String?
    public let fileURL: URL?

    public init(
        id: UUID = UUID(),
        name: String,
        mimeType: String,
        kind: Kind,
        inlineData: Data? = nil,
        textContent: String? = nil,
        fileURL: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.mimeType = mimeType
        self.kind = kind
        self.inlineData = inlineData
        self.textContent = textContent
        self.fileURL = fileURL
    }

    public var systemImage: String {
        switch kind {
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .text: return "doc.text"
        case .other: return "paperclip"
        }
    }

    public static func load(from url: URL) -> NotchAttachment? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let name = url.lastPathComponent.isEmpty ? "Attachment" : url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let resourceType = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: ext)

        // 1. Images (.png, .jpg, .jpeg, .heic, .webp, .tiff, .gif, etc.) -> compressed JPEG inlineData
        if resourceType?.conforms(to: .image) == true || ["png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "gif", "bmp"].contains(ext) {
            if let image = NSImage(contentsOf: url),
               let jpeg = compressImageToJPEG(image, maxDimension: 1600, maxBytes: maxInlineBytes) {
                return NotchAttachment(
                    name: name,
                    mimeType: "image/jpeg",
                    kind: .image,
                    inlineData: jpeg,
                    fileURL: url
                )
            }
            if let raw = try? Data(contentsOf: url), raw.count <= maxInlineBytes {
                let mime = resourceType?.preferredMIMEType ?? "image/jpeg"
                return NotchAttachment(name: name, mimeType: mime, kind: .image, inlineData: raw, fileURL: url)
            }
            return nil
        }

        // 2. PDF -> raw application/pdf inlineData (capped at 6 MB)
        if resourceType?.conforms(to: .pdf) == true || ext == "pdf" {
            guard let data = try? Data(contentsOf: url), data.count <= maxInlineBytes else { return nil }
            return NotchAttachment(
                name: name,
                mimeType: "application/pdf",
                kind: .pdf,
                inlineData: data,
                fileURL: url
            )
        }

        // 3. Text / Source Code / Structured Data
        let isKnownText = textExtensions.contains(ext)
            || resourceType?.conforms(to: .text) == true
            || resourceType?.conforms(to: .sourceCode) == true
            || resourceType?.conforms(to: .json) == true
            || resourceType?.conforms(to: .xml) == true
            || resourceType?.conforms(to: .yaml) == true

        if isKnownText,
           let raw = try? Data(contentsOf: url),
           raw.count <= 2 * 1024 * 1024,
           let decoded = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1) {
            let trimmed = String(decoded.prefix(maxTextChars))
            let mime = resourceType?.preferredMIMEType ?? "text/plain"
            return NotchAttachment(
                name: name,
                mimeType: mime,
                kind: .text,
                textContent: trimmed,
                fileURL: url
            )
        }

        // 4. Fallback metadata reference for unsupported binary files
        return NotchAttachment(
            name: name,
            mimeType: resourceType?.preferredMIMEType ?? "application/octet-stream",
            kind: .other,
            textContent: "File path: \(url.path)",
            fileURL: url
        )
    }

    public static func fromImage(_ image: NSImage, name: String = "Dropped Image.jpg") -> NotchAttachment? {
        guard let jpeg = compressImageToJPEG(image, maxDimension: 1600, maxBytes: maxInlineBytes) else {
            return nil
        }
        return NotchAttachment(name: name, mimeType: "image/jpeg", kind: .image, inlineData: jpeg)
    }

    public static func fromDroppedText(_ text: String) -> NotchAttachment {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTextChars))
        let preview = trimmed.split(separator: "\n").first.map { String($0.prefix(24)) } ?? "Dropped Text"
        let label = preview.isEmpty ? "Dropped Text" : "\(preview)…"
        return NotchAttachment(
            name: label,
            mimeType: "text/plain",
            kind: .text,
            textContent: trimmed
        )
    }

    private static func compressImageToJPEG(_ image: NSImage, maxDimension: CGFloat, maxBytes: Int) -> Data? {
        var proposed = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            guard let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.80])
        }

        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        guard w > 0, h > 0 else { return nil }

        let scale = min(1.0, maxDimension / max(w, h))
        let targetW = max(1, Int((w * scale).rounded()))
        let targetH = max(1, Int((h * scale).rounded()))

        let rep: NSBitmapImageRep
        if scale < 0.999,
           let ctx = CGContext(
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
            if let scaled = ctx.makeImage() {
                rep = NSBitmapImageRep(cgImage: scaled)
            } else {
                rep = NSBitmapImageRep(cgImage: cgImage)
            }
        } else {
            rep = NSBitmapImageRep(cgImage: cgImage)
        }

        for quality in [0.82, 0.68, 0.52] {
            if let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]),
               data.count <= maxBytes {
                return data
            }
        }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.42])
    }
}

// MARK: - Contextual Notch Chat Message (with Persistent Clickable Slides/Steps)

public struct KiteChatMessage: Codable, Identifiable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case user
        case assistant
        case system
    }

    public let id: UUID
    public let role: Role
    public var text: String
    public var tourStops: [GuidedTourStop]
    public var walkthroughSteps: [WalkthroughStep]
    public var highlightRect: NormalizedRect?
    public var highlightLabel: String?
    public var attachmentNames: [String]
    public var attachmentThumbnails: [Data]
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        tourStops: [GuidedTourStop] = [],
        walkthroughSteps: [WalkthroughStep] = [],
        highlightRect: NormalizedRect? = nil,
        highlightLabel: String? = nil,
        attachmentNames: [String] = [],
        attachmentThumbnails: [Data] = [],
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.tourStops = tourStops
        self.walkthroughSteps = walkthroughSteps
        self.highlightRect = highlightRect
        self.highlightLabel = highlightLabel
        self.attachmentNames = attachmentNames
        self.attachmentThumbnails = attachmentThumbnails
        self.timestamp = timestamp
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try c.decode(Role.self, forKey: .role)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        tourStops = try c.decodeIfPresent([GuidedTourStop].self, forKey: .tourStops) ?? []
        walkthroughSteps = try c.decodeIfPresent([WalkthroughStep].self, forKey: .walkthroughSteps) ?? []
        highlightRect = try c.decodeIfPresent(NormalizedRect.self, forKey: .highlightRect)
        highlightLabel = try c.decodeIfPresent(String.self, forKey: .highlightLabel)
        attachmentNames = try c.decodeIfPresent([String].self, forKey: .attachmentNames) ?? []
        attachmentThumbnails = try c.decodeIfPresent([Data].self, forKey: .attachmentThumbnails) ?? []
        timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
    }
}

// MARK: - Custom Global Hotkeys & App-Specific Auto-Modes

public struct HotkeyBinding: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32 // Carbon modifier bitmask: cmdKey, optionKey, shiftKey, controlKey

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let defaultSummon = HotkeyBinding(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey))
    public static let defaultAbort = HotkeyBinding(keyCode: UInt32(kVK_Escape), modifiers: UInt32(optionKey))
    public static let defaultRegionSelect = HotkeyBinding(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(optionKey))
    public static let defaultDictate = HotkeyBinding(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(optionKey))

    public var isValid: Bool {
        modifiers != 0
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    public var displayString: String {
        var out = ""
        if (modifiers & UInt32(controlKey)) != 0 { out += "⌃" }
        if (modifiers & UInt32(optionKey)) != 0 { out += "⌥" }
        if (modifiers & UInt32(shiftKey)) != 0 { out += "⇧" }
        if (modifiers & UInt32(cmdKey)) != 0 { out += "⌘" }
        out += Self.keyName(for: keyCode)
        return out
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Escape: return "Esc"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key\(keyCode)"
        }
    }
}

public struct AppHotkeySettings: Codable, Equatable, Sendable {
    public var summon: HotkeyBinding = .defaultSummon
    public var emergencyAbort: HotkeyBinding = .defaultAbort
    public var regionSelect: HotkeyBinding = .defaultRegionSelect
    public var dictate: HotkeyBinding = .defaultDictate

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppHotkeySettings()
        summon = try c.decodeIfPresent(HotkeyBinding.self, forKey: .summon) ?? defaults.summon
        emergencyAbort = try c.decodeIfPresent(HotkeyBinding.self, forKey: .emergencyAbort) ?? defaults.emergencyAbort
        regionSelect = try c.decodeIfPresent(HotkeyBinding.self, forKey: .regionSelect) ?? defaults.regionSelect
        dictate = try c.decodeIfPresent(HotkeyBinding.self, forKey: .dictate) ?? defaults.dictate
    }
}

public struct AppModeRule: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var appMatch: String
    public var preferredMode: KiteMode
    public var customInstructions: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        appMatch: String,
        preferredMode: KiteMode,
        customInstructions: String = "",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.appMatch = appMatch
        self.preferredMode = preferredMode
        self.customInstructions = customInstructions
        self.isEnabled = isEnabled
    }

    public func matches(appName: String, bundleID: String?) -> Bool {
        guard isEnabled else { return false }
        let needle = appMatch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return false }
        if appName.localizedCaseInsensitiveContains(needle) {
            return true
        }
        if let bundleID, bundleID.localizedCaseInsensitiveContains(needle) {
            return true
        }
        return false
    }
}

// MARK: - Saved Chat Thread

public struct KiteChatThread: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var messages: [KiteChatMessage]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        messages: [KiteChatMessage] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.messages = messages
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public static func suggestedTitle(from messages: [KiteChatMessage]) -> String {
        let candidate = messages.first(where: { $0.role == .user })?.text
            ?? messages.first?.text
            ?? ""
        let collapsed = candidate
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return "New Chat" }
        if collapsed.count <= 42 {
            return collapsed
        }
        let end = collapsed.index(collapsed.startIndex, offsetBy: 42)
        return String(collapsed[..<end]) + "…"
    }

    public func matches(query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if title.localizedCaseInsensitiveContains(trimmed) { return true }
        return messages.contains { $0.text.localizedCaseInsensitiveContains(trimmed) }
    }
}

// MARK: - Chat / Activity Log Entry

public struct ActivityEntry: Identifiable, Equatable, Sendable {
    public enum Role: String, Sendable {
        case user
        case gemini
        case action
        case system
    }

    public let id: UUID
    public let role: Role
    public let text: String
    public let timestamp: Date

    public init(id: UUID = UUID(), role: Role, text: String, timestamp: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
    }
}
