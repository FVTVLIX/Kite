import Foundation

public struct ContextQuickChip: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let prompt: String

    public init(id: String, title: String, systemImage: String, prompt: String) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.prompt = prompt
    }
}

/// Generates 3 ultra-clean, context-aware 1-tap quick chips tailored to the user's active macOS app.
public enum SmartContextSuggestions {
    private static let devAppNames: Set<String> = [
        "xcode", "code", "visual studio code", "cursor", "terminal", "iterm2",
        "warp", "ghostty", "zed", "android studio", "intellij idea", "pycharm", "webstorm"
    ]

    private static let commsAppNames: Set<String> = [
        "mail", "messages", "slack", "discord", "microsoft teams", "spark", "mimestream", "whatsapp", "telegram"
    ]

    private static let browserAppNames: Set<String> = [
        "safari", "google chrome", "arc", "brave browser", "microsoft edge", "firefox", "dia", "orion", "zen", "vivaldi"
    ]

    public static func chips(forAppName appName: String, hasSelectedRegion: Bool = false) -> [ContextQuickChip] {
        if hasSelectedRegion {
            return [
                ContextQuickChip(
                    id: "explain-area",
                    title: "Explain Area",
                    systemImage: "sparkles",
                    prompt: "Explain clearly what is inside my selected screen area and anything important I should notice."
                ),
                ContextQuickChip(
                    id: "extract-text",
                    title: "Copy Text",
                    systemImage: "doc.on.doc",
                    prompt: "Extract the key text or data inside my selected area and copy it cleanly to my clipboard."
                ),
                ContextQuickChip(
                    id: "save-area-note",
                    title: "Save Note",
                    systemImage: "note.text.badge.plus",
                    prompt: "Summarize what is inside my selected screen area into clean bullet points and save it as an Apple Note."
                )
            ]
        }

        let lower = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if browserAppNames.contains(lower) {
            return [
                ContextQuickChip(
                    id: "tour-page",
                    title: "Tour Page",
                    systemImage: "sparkles",
                    prompt: "Give me a quick guided tour of the most important parts of this page and what's going on here."
                ),
                ContextQuickChip(
                    id: "summarize-page",
                    title: "Summarize",
                    systemImage: "text.alignleft",
                    prompt: "Summarize the main content on this web page into crisp, helpful bullet points."
                ),
                ContextQuickChip(
                    id: "save-page-note",
                    title: "Save Note",
                    systemImage: "note.text.badge.plus",
                    prompt: "Summarize this page along with its URL and save it as a clean new Apple Note."
                )
            ]
        }

        if devAppNames.contains(lower) {
            return [
                ContextQuickChip(
                    id: "spot-issue",
                    title: "Spot Issue",
                    systemImage: "ladybug",
                    prompt: "Inspect my screen for any errors, warnings, or bugs, highlight what's wrong, and explain how to fix it."
                ),
                ContextQuickChip(
                    id: "explain-code",
                    title: "Explain Code",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    prompt: "Explain clearly what the visible code or terminal output is doing and point out anything notable."
                ),
                ContextQuickChip(
                    id: "dev-tasks",
                    title: "Next Steps",
                    systemImage: "checklist",
                    prompt: "Give me a guided tour of the key areas on screen and suggest the best next step."
                )
            ]
        }

        if commsAppNames.contains(lower) {
            return [
                ContextQuickChip(
                    id: "draft-reply",
                    title: "Draft Reply",
                    systemImage: "arrowshape.turn.up.left",
                    prompt: "Read the visible message thread and draft a clear, natural reply I can review."
                ),
                ContextQuickChip(
                    id: "polish-text",
                    title: "Polish",
                    systemImage: "wand.and.stars",
                    prompt: "Rewrite my selected text to be clearer and sharper while keeping my tone, then insert it in place."
                ),
                ContextQuickChip(
                    id: "extract-reminders",
                    title: "Action Items",
                    systemImage: "checklist",
                    prompt: "Extract any concrete follow-up tasks or deadlines from this conversation and add the top one to Apple Reminders."
                )
            ]
        }

        return [
            ContextQuickChip(
                id: "tour-screen",
                title: "Tour Screen",
                systemImage: "sparkles",
                prompt: "Give me a helpful guided tour of what's on my screen right now and point out the key areas."
            ),
            ContextQuickChip(
                id: "whats-here",
                title: "What's Here?",
                systemImage: "scope",
                prompt: "Look closely at what is directly at my cursor, highlight just that area, and explain it clearly."
            ),
            ContextQuickChip(
                id: "action-items",
                title: "Save Note",
                systemImage: "note.text.badge.plus",
                prompt: "Summarize the key points visible on my screen and save them as a new Apple Note."
            )
        ]
    }
}
