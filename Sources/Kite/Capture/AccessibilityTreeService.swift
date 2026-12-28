import Foundation
import AppKit
import CoreGraphics
import ApplicationServices

/// Represents a clickable or inspectable macOS UI element extracted from the Accessibility (`AXUIElement`) tree,
/// normalized into `0..1000` top-left display coordinates for pixel-accurate Gemini grounding and clicking.
public struct AccessibleUIElement: Identifiable, Equatable, Sendable {
    public let id: Int
    public let role: String
    public let title: String
    public let valuePreview: String
    public let rect: NormalizedRect

    public var center: NormalizedPoint {
        rect.center
    }

    public init(id: Int, role: String, title: String, valuePreview: String = "", rect: NormalizedRect) {
        self.id = id
        self.role = role
        self.title = title
        self.valuePreview = valuePreview
        self.rect = rect
    }

    public var promptLine: String {
        let shortRole = role.replacingOccurrences(of: "AX", with: "")
        let label = !title.isEmpty ? "\"\(title)\"" : (!valuePreview.isEmpty ? "\"\(valuePreview)\"" : "(unlabeled)")
        return "#\(id) \(shortRole) \(label) @ (\(Int(center.x.rounded())), \(Int(center.y.rounded()))) box[\(Int(rect.x.rounded())),\(Int(rect.y.rounded())),\(Int(rect.width.rounded())),\(Int(rect.height.rounded()))]"
    }
}

public struct AccessibilityTreeSnapshot: Sendable {
    public let elements: [AccessibleUIElement]
    public let elementUnderCursor: AccessibleUIElement?

    public static let empty = AccessibilityTreeSnapshot(elements: [], elementUnderCursor: nil)

    public init(elements: [AccessibleUIElement], elementUnderCursor: AccessibleUIElement? = nil) {
        self.elements = elements
        self.elementUnderCursor = elementUnderCursor
    }
}

/// Fast, bounded-budget macOS Accessibility tree walker that extracts real interactive elements
/// (buttons, fields, tabs, links, checkboxes, menu items) and the exact element under the user's cursor.
public enum AccessibilityTreeService {
    private static let interactiveRoles: Set<String> = [
        "AXButton",
        "AXTextField",
        "AXTextArea",
        "AXSearchField",
        "AXComboBox",
        "AXCheckBox",
        "AXRadioButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXMenuItem",
        "AXMenuBarItem",
        "AXTab",
        "AXLink",
        "AXSlider",
        "AXDisclosureTriangle",
        "AXIncrementor",
        "AXCell",
        "AXRow",
        "AXToolbarButton"
    ]

    /// Captures up to `maxElements` visible interactive UI elements from `targetApp`'s focused window
    /// plus the exact element at `cursorPoint` (if any), bounded strictly by `timeBudgetSeconds`.
    public static func captureTree(
        for targetApp: NSRunningApplication?,
        displayBounds: CGRect,
        cursorPoint: NormalizedPoint? = nil,
        maxElements: Int = 55,
        maxDepth: Int = 7,
        timeBudgetSeconds: TimeInterval = 0.16
    ) -> AccessibilityTreeSnapshot {
        guard AXIsProcessTrusted(),
              let pid = targetApp?.processIdentifier,
              displayBounds.width > 0,
              displayBounds.height > 0 else {
            return .empty
        }

        let deadline = Date().addingTimeInterval(timeBudgetSeconds)
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.25)

        var roots: [AXUIElement] = []
        if let focusedWindow = copyElementAttribute(appEl, attribute: kAXFocusedWindowAttribute as CFString) {
            roots.append(focusedWindow)
        } else if let mainWindow = copyElementAttribute(appEl, attribute: kAXMainWindowAttribute as CFString) {
            roots.append(mainWindow)
        }

        // Also capture the exact UI element under the user's cursor via system-wide AX hit-test!
        var underCursorElement: AccessibleUIElement?
        if let cursorPoint {
            let cgPoint = CoordinateMapper.toCGEventPoint(cursorPoint, displayBounds: displayBounds)
            let sysWide = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(sysWide, 0.20)
            var hitRef: AXUIElement?
            if AXUIElementCopyElementAtPosition(sysWide, Float(cgPoint.x), Float(cgPoint.y), &hitRef) == .success,
               let hitEl = hitRef,
               let parsed = extractElement(hitEl, id: 0, displayBounds: displayBounds, requireInteractiveRole: false) {
                underCursorElement = parsed
            }
        }

        guard !roots.isEmpty else {
            return AccessibilityTreeSnapshot(elements: [], elementUnderCursor: underCursorElement)
        }

        var results: [AccessibleUIElement] = []
        var queue: [(AXUIElement, Int)] = roots.map { ($0, 0) }
        var queueIndex = 0
        var seenSignatures = Set<String>()

        while queueIndex < queue.count && results.count < maxElements {
            if Date() >= deadline { break }
            let (node, depth) = queue[queueIndex]
            queueIndex += 1

            if let item = extractElement(node, id: results.count + 1, displayBounds: displayBounds, requireInteractiveRole: true) {
                let sig = "\(item.role)|\(item.title)|\(Int(item.rect.x / 4))|\(Int(item.rect.y / 4))"
                if seenSignatures.insert(sig).inserted {
                    results.append(item)
                }
            }

            if depth < maxDepth {
                let children = copyChildren(node)
                for child in children.prefix(40) {
                    queue.append((child, depth + 1))
                }
            }
        }

        return AccessibilityTreeSnapshot(
            elements: results,
            elementUnderCursor: underCursorElement
        )
    }

    /// Formats the Accessibility UI catalog compactly for Gemini prompts.
    public static func formatPromptSection(
        elements: [AccessibleUIElement],
        elementUnderCursor: AccessibleUIElement?
    ) -> String {
        var lines: [String] = []
        if let under = elementUnderCursor {
            let role = under.role.replacingOccurrences(of: "AX", with: "")
            let label = !under.title.isEmpty ? "\"\(under.title)\"" : (!under.valuePreview.isEmpty ? "\"\(under.valuePreview)\"" : "(unlabeled)")
            lines.append("Element Directly Under Cursor: \(role) \(label) box[\(Int(under.rect.x.rounded())),\(Int(under.rect.y.rounded())),\(Int(under.rect.width.rounded())),\(Int(under.rect.height.rounded()))]")
        }
        if !elements.isEmpty {
            lines.append("[Interactive UI Elements in Active Window (exact 0..1000 coords)]")
            for el in elements {
                lines.append(el.promptLine)
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private AX Helpers

    private static func extractElement(
        _ el: AXUIElement,
        id: Int,
        displayBounds: CGRect,
        requireInteractiveRole: Bool
    ) -> AccessibleUIElement? {
        let role = copyStringAttribute(el, attribute: kAXRoleAttribute as CFString) ?? ""
        if requireInteractiveRole && !interactiveRoles.contains(role) {
            return nil
        }

        guard let frame = copyFrame(el),
              frame.width >= 6,
              frame.height >= 6,
              frame.intersects(displayBounds) else {
            return nil
        }

        let title = firstNonEmpty([
            copyStringAttribute(el, attribute: kAXTitleAttribute as CFString),
            copyStringAttribute(el, attribute: kAXDescriptionAttribute as CFString),
            copyStringAttribute(el, attribute: kAXHelpAttribute as CFString),
            copyStringAttribute(el, attribute: kAXPlaceholderValueAttribute as CFString)
        ])

        let rawValue = copyStringAttribute(el, attribute: kAXValueAttribute as CFString) ?? ""
        let valuePreview = String(rawValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))

        // Skip unlabeled layout cells/rows unless directly under cursor
        if requireInteractiveRole && title.isEmpty && valuePreview.isEmpty && (role == "AXRow" || role == "AXCell") {
            return nil
        }

        let normRect = normalize(frame: frame, displayBounds: displayBounds)
        return AccessibleUIElement(
            id: id,
            role: role,
            title: String(title.prefix(64)),
            valuePreview: valuePreview,
            rect: normRect
        )
    }

    public static func normalize(frame: CGRect, displayBounds: CGRect) -> NormalizedRect {
        let clampedMinX = max(frame.minX, displayBounds.minX)
        let clampedMinY = max(frame.minY, displayBounds.minY)
        let clampedMaxX = min(frame.maxX, displayBounds.maxX)
        let clampedMaxY = min(frame.maxY, displayBounds.maxY)

        let nx = Double((clampedMinX - displayBounds.origin.x) / displayBounds.width) * 1000.0
        let ny = Double((clampedMinY - displayBounds.origin.y) / displayBounds.height) * 1000.0
        let nw = Double(max(0, clampedMaxX - clampedMinX) / displayBounds.width) * 1000.0
        let nh = Double(max(0, clampedMaxY - clampedMinY) / displayBounds.height) * 1000.0
        return NormalizedRect(x: nx, y: ny, width: nw, height: nh)
    }

    private static func copyStringAttribute(_ el: AXUIElement, attribute: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute, &ref) == .success, let str = ref as? String else {
            return nil
        }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func copyElementAttribute(_ el: AXUIElement, attribute: CFString) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute, &ref) == .success, let cf = ref else {
            return nil
        }
        return (cf as! AXUIElement)
    }

    private static func copyChildren(_ el: AXUIElement) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &ref) == .success,
              let list = ref as? [AXUIElement] else {
            return []
        }
        return list
    }

    private static func copyFrame(_ el: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef,
              let sizeVal = sizeRef else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz) else {
            return nil
        }
        return CGRect(origin: pt, size: sz)
    }

    private static func firstNonEmpty(_ items: [String?]) -> String {
        for item in items {
            if let s = item, !s.isEmpty {
                return s
            }
        }
        return ""
    }
}
