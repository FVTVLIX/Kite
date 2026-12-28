import Foundation
import AppKit
import ApplicationServices

/// Reads the active browser tab URL safely via Accessibility (zero Apple Events permission dialogs)
/// and sanitizes sensitive query parameters (tokens, OAuth codes, API keys) before sending to Gemini.
public enum BrowserContextService {
    public static let knownBrowserBundleIDs: Set<String> = [
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.google.chrome.beta",
        "company.thebrowser.browser",      // Arc
        "company.thebrowser.dia",          // Dia
        "com.brave.browser",
        "com.microsoft.edgemac",
        "com.kagi.kagimacOS",              // Orion
        "org.mozilla.firefox",
        "app.zen-browser.zen",
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera"
    ]

    private static let sensitiveQueryKeys: Set<String> = [
        "token", "access_token", "id_token", "refresh_token", "auth", "key", "api_key",
        "apikey", "secret", "password", "passwd", "pwd", "code", "session", "session_id",
        "sig", "signature", "jwt", "credential", "credentials"
    ]

    public static func isBrowser(bundleID: String) -> Bool {
        knownBrowserBundleIDs.contains(bundleID.lowercased())
    }

    /// Reads the active browser URL via Accessibility (`AXDocument` on the focused window or web area,
    /// falling back to the address bar `AXTextField` value). Fast, bounded, and strictly read-only.
    public static func readActiveBrowserURL(for app: NSRunningApplication?, redactedBundleIDs: [String] = []) -> String {
        guard let app,
              let bundleID = app.bundleIdentifier,
              isBrowser(bundleID: bundleID),
              !redactedBundleIDs.map({ $0.lowercased() }).contains(bundleID.lowercased()),
              AXIsProcessTrusted() else {
            return ""
        }

        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appEl, 0.25)

        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef else {
            return ""
        }
        let winEl = winRef as! AXUIElement

        // 1. Fast path: AXDocument attribute directly on the window (Safari & many WebKit/Chromium builds)
        if let docURL = readStringAttribute(winEl, attribute: kAXDocumentAttribute as CFString),
           let clean = sanitizeURLString(docURL) {
            return clean
        }

        // 2. Bounded BFS over top-level toolbar/web area (depth <= 5, max 40 nodes, max 60ms)
        let deadline = Date().addingTimeInterval(0.06)
        var queue: [(AXUIElement, Int)] = [(winEl, 0)]
        var visited = 0

        while !queue.isEmpty && visited < 40 && Date() < deadline {
            let (node, depth) = queue.removeFirst()
            visited += 1

            let role = readStringAttribute(node, attribute: kAXRoleAttribute as CFString) ?? ""

            if role == "AXWebArea" {
                if let axURL = readURLAttribute(node), let clean = sanitizeURLString(axURL) {
                    return clean
                }
            }

            if role == "AXTextField" || role == "AXComboBox" {
                let desc = (readStringAttribute(node, attribute: kAXDescriptionAttribute as CFString) ?? "").lowercased()
                let title = (readStringAttribute(node, attribute: kAXTitleAttribute as CFString) ?? "").lowercased()
                let id = (readStringAttribute(node, attribute: kAXIdentifierAttribute as CFString) ?? "").lowercased()
                let looksLikeAddressBar = desc.contains("address") || desc.contains("url") || desc.contains("location")
                    || title.contains("address") || title.contains("url")
                    || id.contains("address") || id.contains("url") || id.contains("omnibox")

                if looksLikeAddressBar,
                   let val = readStringAttribute(node, attribute: kAXValueAttribute as CFString),
                   let clean = sanitizeURLString(val) {
                    return clean
                }
            }

            if depth < 5 {
                var childrenRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                   let children = childrenRef as? [AXUIElement] {
                    for child in children.prefix(12) {
                        queue.append((child, depth + 1))
                    }
                }
            }
        }

        return ""
    }

    /// Normalizes a raw browser URL string and strips sensitive query params (`token`, `key`, `code`, `password`, etc.).
    public static func sanitizeURLString(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Ignore internal browser blank/settings/extension pages with secrets or file:// local paths unless useful
        if !trimmed.contains("://") {
            // Address bars in Safari/Chrome often omit "https://" (e.g., "github.com/FVTVLIX/Kite")
            if trimmed.contains(".") && !trimmed.contains(" ") {
                trimmed = "https://\(trimmed)"
            } else {
                return nil
            }
        }

        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host, !host.isEmpty else {
            return nil
        }

        // Redact sensitive userinfo or sensitive query parameters
        comps.user = nil
        comps.password = nil
        if let items = comps.queryItems, !items.isEmpty {
            comps.queryItems = items.map { item in
                if sensitiveQueryKeys.contains(item.name.lowercased()) {
                    return URLQueryItem(name: item.name, value: "REDACTED")
                }
                return item
            }
        }

        let result = comps.string ?? trimmed
        return String(result.prefix(240))
    }

    private static func readStringAttribute(_ el: AXUIElement, attribute: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute, &ref) == .success else { return nil }
        if let str = ref as? String, !str.isEmpty { return str }
        if let url = ref as? URL { return url.absoluteString }
        return nil
    }

    private static func readURLAttribute(_ el: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, "AXURL" as CFString, &ref) == .success else { return nil }
        if let url = ref as? URL { return url.absoluteString }
        if let str = ref as? String { return str }
        return nil
    }
}
