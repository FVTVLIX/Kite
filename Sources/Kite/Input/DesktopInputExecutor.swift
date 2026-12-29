import Foundation
import AppKit
import CoreGraphics
import ApplicationServices
import Carbon.HIToolbox

// MARK: - Coordinate Mapper (Normalized 0..1000 <-> CGEvent / SwiftUI Overlay)

public enum CoordinateMapper {
    /// Converts normalized (0...1000, top-left origin) point into global CGEvent top-left display coordinates.
    public static func toCGEventPoint(_ point: NormalizedPoint, displayBounds: CGRect) -> CGPoint {
        let x = displayBounds.origin.x + (CGFloat(point.x) / 1000.0) * displayBounds.width
        let y = displayBounds.origin.y + (CGFloat(point.y) / 1000.0) * displayBounds.height
        return CGPoint(x: x, y: y)
    }

    /// Converts normalized (0...1000, top-left origin) point into local SwiftUI canvas coordinates (top-left origin).
    public static func toOverlayPoint(_ point: NormalizedPoint, canvasSize: CGSize) -> CGPoint {
        CGPoint(
            x: (CGFloat(point.x) / 1000.0) * canvasSize.width,
            y: (CGFloat(point.y) / 1000.0) * canvasSize.height
        )
    }

    /// Converts normalized (0...1000) rect into local SwiftUI canvas rect.
    public static func toOverlayRect(_ rect: NormalizedRect, canvasSize: CGSize) -> CGRect {
        CGRect(
            x: (CGFloat(rect.x) / 1000.0) * canvasSize.width,
            y: (CGFloat(rect.y) / 1000.0) * canvasSize.height,
            width: (CGFloat(rect.width) / 1000.0) * canvasSize.width,
            height: (CGFloat(rect.height) / 1000.0) * canvasSize.height
        )
    }

    /// Converts a SwiftUI overlay point back to normalized 0..1000 coordinates.
    public static func toNormalizedPoint(_ point: CGPoint, canvasSize: CGSize) -> NormalizedPoint {
        guard canvasSize.width > 0, canvasSize.height > 0 else {
            return NormalizedPoint(x: 500, y: 500)
        }
        return NormalizedPoint(
            x: Double(point.x / canvasSize.width) * 1000.0,
            y: Double(point.y / canvasSize.height) * 1000.0
        )
    }
}

// MARK: - Safety Gate (Freefall-inspired Guardrails)

public enum SafetyGate {
    private static let sensitiveKeywords = [
        "pay", "purchase", "buy now", "checkout", "place order", "transfer", "wire",
        "delete", "erase", "remove permanently", "empty trash", "format", "rm -rf",
        "send email", "submit", "authorize", "approve", "sign in", "password", "2fa", "otp",
        "sudo", "grant permission", "allow access"
    ]

    /// Returns a confirmation prompt if the action looks sensitive or destructive.
    public static func evaluate(
        action: DesktopAction,
        context: ScreenContextSnapshot?,
        settings: AppSettings
    ) -> ActionConfirmation? {
        guard settings.requireConfirmationForSensitiveActions else { return nil }

        // Pure visual/clipboard/non-destructive workspace creation actions don't require destructive confirmation
        switch action.kind {
        case .annotateBox, .annotateArrow, .clearAnnotations, .copyToClipboard,
             .createNote, .createReminder, .createCalendarEvent, .draftEmail, .revealInFinder,
             .controlMedia, .draftMessage, .browserTabs,
             .saveMemory, .forgetMemory, .saveWorkflow, .showWalkthrough, .guidedTour,
             .wait, .finish, .move:
            return nil
        default:
            break
        }

        // 1. Check if typing into a password/secure text field
        if let focused = context?.focusedElementSummary.lowercased(),
           focused.contains("securetextfield") || focused.contains("password") {
            return ActionConfirmation(
                action: action,
                reason: "A secure password field is focused.",
                summary: action.intent
            )
        }

        // 2. Check if active app is in the sensitive/redacted list
        if let bundleID = context?.activeAppBundleID.lowercased(),
           settings.redactedBundleIDs.map({ $0.lowercased() }).contains(bundleID) {
            return ActionConfirmation(
                action: action,
                reason: "Active app (\(context?.activeAppName ?? bundleID)) is protected.",
                summary: action.intent
            )
        }

        // 3. Check action intent / typed text for high-risk verbs
        var corpus = action.intent.lowercased()
        if case .typeText(let text, _) = action.kind {
            corpus += " " + text.lowercased()
        }
        if let matched = sensitiveKeywords.first(where: { corpus.contains($0) }) {
            return ActionConfirmation(
                action: action,
                reason: "Action involves sensitive operation (\"\(matched)\").",
                summary: action.intent
            )
        }

        return nil
    }
}

// MARK: - Native CGEvent Desktop Executor

public enum DesktopInputError: LocalizedError {
    case accessibilityDenied
    case userInterrupted

    public var errorDescription: String? {
        switch self {
        case .accessibilityDenied:
            return "Accessibility permission is required for Computer Use. Enable Kite in System Settings → Privacy & Security → Accessibility."
        case .userInterrupted:
            return "Paused because you moved the mouse."
        }
    }
}

public final class DesktopInputExecutor: @unchecked Sendable {
    private var lastSyntheticPoint: CGPoint?

    public init() {}

    public static func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    public static func requestAccessibilityPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    /// Detects if the user physically moved the mouse significantly since our last synthetic move.
    public func didUserTakeOverMouse(threshold: CGFloat = 90) -> Bool {
        guard let last = lastSyntheticPoint else { return false }
        guard let current = CGEvent(source: nil)?.location else { return false }
        let dist = hypot(current.x - last.x, current.y - last.y)
        return dist > threshold
    }

    public func resetTracking() {
        lastSyntheticPoint = nil
    }

    @discardableResult
    public func execute(_ action: DesktopAction, displayBounds: CGRect) async throws -> String? {
        // Native macOS workspace & app integration actions don't require Accessibility event synthesis
        switch action.kind {
        case .openApp(let appName):
            try await openApplication(named: appName)
            return "Opened \(appName)."
        case .openURL(let urlString):
            try await openWebURL(urlString)
            return "Opened link."
        case .copyToClipboard(let text):
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            return "Copied to clipboard."
        case .createNote(let title, let body, let folder):
            return try await MacOSIntegrationTools.createNote(title: title, body: body, folder: folder)
        case .createReminder(let title, let notes, let listName):
            return try await MacOSIntegrationTools.createReminder(title: title, notes: notes, listName: listName)
        case .createCalendarEvent(let title, let startISO, let endISO, let notes):
            return try await MacOSIntegrationTools.createCalendarEvent(title: title, startISO: startISO, endISO: endISO, notes: notes)
        case .draftEmail(let to, let subject, let body):
            return try await MacOSIntegrationTools.draftEmail(to: to, subject: subject, body: body)
        case .revealInFinder(let path):
            return try await MacOSIntegrationTools.revealInFinder(path: path)
        case .runShortcut(let name, let input):
            return try await MacOSIntegrationTools.runShortcut(name: name, input: input)
        case .controlMedia(let command, let app):
            return try await MacOSIntegrationTools.controlMedia(command: command, app: app)
        case .draftMessage(let recipient, let body):
            return try await MacOSIntegrationTools.draftMessage(recipient: recipient, body: body)
        case .browserTabs(let action, let url):
            return try await MacOSIntegrationTools.browserTabs(action: action, url: url)
        default:
            break
        }

        guard Self.hasAccessibilityPermission() else {
            throw DesktopInputError.accessibilityDenied
        }

        switch action.kind {
        case .move(let point):
            let cgPt = CoordinateMapper.toCGEventPoint(point, displayBounds: displayBounds)
            moveMouse(to: cgPt)

        case .click(let point):
            let cgPt = CoordinateMapper.toCGEventPoint(point, displayBounds: displayBounds)
            moveMouse(to: cgPt)
            try await Task.sleep(nanoseconds: 55_000_000)
            postMouseClick(at: cgPt, button: .left, clickCount: 1)

        case .doubleClick(let point):
            let cgPt = CoordinateMapper.toCGEventPoint(point, displayBounds: displayBounds)
            moveMouse(to: cgPt)
            try await Task.sleep(nanoseconds: 55_000_000)
            postMouseClick(at: cgPt, button: .left, clickCount: 1)
            try await Task.sleep(nanoseconds: 45_000_000)
            postMouseClick(at: cgPt, button: .left, clickCount: 2)

        case .rightClick(let point):
            let cgPt = CoordinateMapper.toCGEventPoint(point, displayBounds: displayBounds)
            moveMouse(to: cgPt)
            try await Task.sleep(nanoseconds: 55_000_000)
            postMouseClick(at: cgPt, button: .right, clickCount: 1)

        case .drag(let from, let to):
            let start = CoordinateMapper.toCGEventPoint(from, displayBounds: displayBounds)
            let end = CoordinateMapper.toCGEventPoint(to, displayBounds: displayBounds)
            moveMouse(to: start)
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left)?.post(tap: .cghidEventTap)
            let steps = 14
            for i in 1...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let pt = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
                CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
                lastSyntheticPoint = pt
                try await Task.sleep(nanoseconds: 16_000_000)
            }
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: end, mouseButton: .left)?.post(tap: .cghidEventTap)

        case .typeText(let text, let pressEnter):
            try await typeUnicodeString(text)
            if pressEnter {
                try await Task.sleep(nanoseconds: 40_000_000)
                postKeyCombo(["return"])
            }

        case .pressKey(let keys):
            postKeyCombo(keys)

        case .scroll(let point, let dx, let dy):
            let cgPt = CoordinateMapper.toCGEventPoint(point, displayBounds: displayBounds)
            moveMouse(to: cgPt)
            if let scrollEvent = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .line,
                wheelCount: 2,
                wheel1: Int32(dy),
                wheel2: Int32(dx),
                wheel3: 0
            ) {
                scrollEvent.post(tap: .cghidEventTap)
            }

        case .insertText(let text):
            try await pasteTextPreservingClipboard(text)
            return "Inserted text."

        case .openApp, .openURL, .copyToClipboard,
             .createNote, .createReminder, .createCalendarEvent, .draftEmail, .revealInFinder, .runShortcut,
             .controlMedia, .draftMessage, .browserTabs,
             .saveMemory, .forgetMemory, .saveWorkflow:
            return nil

        case .wait(let seconds):
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return nil

        case .annotateBox, .annotateArrow, .clearAnnotations, .showWalkthrough, .guidedTour, .finish:
            break
        }
        return nil
    }

    // MARK: - Native macOS App / URL / Smart Insert Actions

    private func openApplication(named name: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        await MainActor.run {
            let candidates = [
                "/Applications/\(trimmed).app",
                "/System/Applications/\(trimmed).app",
                "/System/Applications/Utilities/\(trimmed).app",
                "\(NSHomeDirectory())/Applications/\(trimmed).app"
            ]
            if let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
                return
            }
            // Fallback to `open -a` which resolves app names via LaunchServices
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            task.arguments = ["-a", trimmed]
            try? task.run()
        }
        try await Task.sleep(nanoseconds: 450_000_000)
    }

    private func openWebURL(_ raw: String) async throws {
        var str = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !str.contains("://") {
            str = "https://" + str
        }
        guard let url = URL(string: str) else { return }
        await MainActor.run {
            _ = NSWorkspace.shared.open(url)
        }
        try await Task.sleep(nanoseconds: 350_000_000)
    }

    /// Pastes rich/multiline text cleanly into the currently focused app ("Help Me Write")
    /// and restores the user's previous clipboard contents afterward.
    private func pasteTextPreservingClipboard(_ text: String) async throws {
        let previousClipboard: String? = await MainActor.run {
            let pb = NSPasteboard.general
            let old = pb.string(forType: .string)
            pb.clearContents()
            pb.setString(text, forType: .string)
            return old
        }
        try await Task.sleep(nanoseconds: 60_000_000)
        postKeyCombo(["cmd", "v"])
        try await Task.sleep(nanoseconds: 140_000_000)
        if let previousClipboard {
            await MainActor.run {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(previousClipboard, forType: .string)
            }
        }
    }

    // MARK: - Low-Level CGEvent Primitives

    private func moveMouse(to point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        lastSyntheticPoint = point
    }

    private func postMouseClick(at point: CGPoint, button: CGMouseButton, clickCount: Int64) {
        let downType: CGEventType = button == .right ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = button == .right ? .rightMouseUp : .leftMouseUp

        if let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: point, mouseButton: button) {
            down.setIntegerValueField(.mouseEventClickState, value: clickCount)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(mouseEventSource: nil, mouseType: upType, mouseCursorPosition: point, mouseButton: button) {
            up.setIntegerValueField(.mouseEventClickState, value: clickCount)
            up.post(tap: .cghidEventTap)
        }
        lastSyntheticPoint = point
    }

    private func typeUnicodeString(_ text: String) async throws {
        for scalar in text.utf16 {
            var unit = scalar
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
                up.post(tap: .cghidEventTap)
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func postKeyCombo(_ keys: [String]) {
        var flags: CGEventFlags = []
        var keyCode: CGKeyCode?

        for raw in keys {
            let token = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            switch token {
            case "cmd", "command", "meta", "super":
                flags.insert(.maskCommand)
            case "shift":
                flags.insert(.maskShift)
            case "opt", "option", "alt":
                flags.insert(.maskAlternate)
            case "ctrl", "control":
                flags.insert(.maskControl)
            default:
                keyCode = Self.keyCode(for: token)
            }
        }

        guard let code = keyCode else { return }
        if let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }

    public static func keyCode(for token: String) -> CGKeyCode? {
        let map: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D,
            "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H,
            "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P,
            "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
            "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
            "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7,
            "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "return": kVK_Return, "enter": kVK_Return,
            "tab": kVK_Tab, "space": kVK_Space,
            "delete": kVK_Delete, "backspace": kVK_Delete,
            "escape": kVK_Escape, "esc": kVK_Escape,
            "up": kVK_UpArrow, "down": kVK_DownArrow,
            "left": kVK_LeftArrow, "right": kVK_RightArrow,
            "slash": kVK_ANSI_Slash, "/": kVK_ANSI_Slash,
            "period": kVK_ANSI_Period, ".": kVK_ANSI_Period,
            "comma": kVK_ANSI_Comma, ",": kVK_ANSI_Comma,
            "minus": kVK_ANSI_Minus, "-": kVK_ANSI_Minus,
            "equal": kVK_ANSI_Equal, "=": kVK_ANSI_Equal
        ]
        return map[token].map { CGKeyCode($0) }
    }
}
