import SwiftUI
import AppKit

// MARK: - Structured Markdown AST

public enum MarkdownBlock: Equatable, Identifiable, Sendable {
    case paragraph(id: Int, text: String)
    case heading(id: Int, level: Int, text: String)
    case bulletItem(id: Int, text: String)
    case numberedItem(id: Int, number: String, text: String)
    case blockquote(id: Int, text: String)
    case codeBlock(id: Int, language: String?, code: String)

    public var id: Int {
        switch self {
        case .paragraph(let id, _),
             .heading(let id, _, _),
             .bulletItem(let id, _),
             .numberedItem(let id, _, _),
             .blockquote(let id, _),
             .codeBlock(let id, _, _):
            return id
        }
    }
}

// MARK: - Pure Swift Streaming-Safe Markdown Parser

public enum MarkdownMessageParser {
    public static func parse(_ raw: String) -> [MarkdownBlock] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        var blocks: [MarkdownBlock] = []
        var paragraphLines: [String] = []
        var inCodeFence = false
        var codeLanguage: String?
        var codeLines: [String] = []

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            var start = 0
            var end = paragraphLines.count
            while start < end && paragraphLines[start].trimmingCharacters(in: .whitespaces).isEmpty {
                start += 1
            }
            while end > start && paragraphLines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                end -= 1
            }
            if start < end {
                let text = paragraphLines[start..<end].joined(separator: "\n")
                blocks.append(.paragraph(id: blocks.count, text: text))
            }
            paragraphLines.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if inCodeFence {
                if trimmed.hasPrefix("```") {
                    blocks.append(
                        .codeBlock(
                            id: blocks.count,
                            language: codeLanguage,
                            code: codeLines.joined(separator: "\n")
                        )
                    )
                    inCodeFence = false
                    codeLanguage = nil
                    codeLines.removeAll(keepingCapacity: true)
                } else {
                    codeLines.append(line)
                }
                continue
            }

            if trimmed.hasPrefix("```") {
                flushParagraph()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                codeLanguage = lang.isEmpty ? nil : lang
                codeLines.removeAll(keepingCapacity: true)
                inCodeFence = true
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if let (level, headingText) = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(id: blocks.count, level: level, text: headingText))
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                var remainder = String(trimmed.dropFirst())
                if remainder.hasPrefix(" ") {
                    remainder.removeFirst()
                }
                blocks.append(.blockquote(id: blocks.count, text: remainder))
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushParagraph()
                let itemText = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                blocks.append(.bulletItem(id: blocks.count, text: itemText))
                continue
            }

            if let (number, itemText) = parseNumberedItem(trimmed) {
                flushParagraph()
                blocks.append(.numberedItem(id: blocks.count, number: number, text: itemText))
                continue
            }

            paragraphLines.append(line)
        }

        if inCodeFence {
            blocks.append(
                .codeBlock(
                    id: blocks.count,
                    language: codeLanguage,
                    code: codeLines.joined(separator: "\n")
                )
            )
        } else {
            flushParagraph()
        }

        return blocks
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var count = 0
        var index = trimmed.startIndex
        while index < trimmed.endIndex && trimmed[index] == "#" && count < 6 {
            count += 1
            index = trimmed.index(after: index)
        }
        guard count >= 1, index < trimmed.endIndex, trimmed[index] == " " else {
            return nil
        }
        let remainder = trimmed[trimmed.index(after: index)...].trimmingCharacters(in: .whitespaces)
        guard !remainder.isEmpty else { return nil }
        return (count, remainder)
    }

    private static func parseNumberedItem(_ trimmed: String) -> (String, String)? {
        var index = trimmed.startIndex
        while index < trimmed.endIndex && trimmed[index].isASCII && trimmed[index].isNumber {
            index = trimmed.index(after: index)
        }
        guard index > trimmed.startIndex, index < trimmed.endIndex, trimmed[index] == "." else {
            return nil
        }
        let afterDot = trimmed.index(after: index)
        guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " else {
            return nil
        }
        let digits = String(trimmed[..<index])
        let remainder = trimmed[trimmed.index(after: afterDot)...].trimmingCharacters(in: .whitespaces)
        guard !remainder.isEmpty else { return nil }
        return (digits, remainder)
    }
}

// MARK: - Native SwiftUI Markdown Renderer

public struct MarkdownMessageView: View {
    public let text: String
    public let accentColor: Color

    public init(text: String, accentColor: Color) {
        self.text = text
        self.accentColor = accentColor
    }

    public var body: some View {
        let blocks = MarkdownMessageParser.parse(text)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks) { block in
                switch block {
                case .paragraph(_, let content):
                    inlineMarkdownText(content)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineSpacing(2.2)

                case .heading(_, let level, let content):
                    inlineMarkdownText(content)
                        .font(.system(size: headingSize(for: level), weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.top, 2)

                case .bulletItem(_, let content):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                        inlineMarkdownText(content)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(.white.opacity(0.94))
                            .lineSpacing(2.0)
                    }

                case .numberedItem(_, let number, let content):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(number).")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.62))
                        inlineMarkdownText(content)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(.white.opacity(0.94))
                            .lineSpacing(2.0)
                    }

                case .blockquote(_, let content):
                    HStack(alignment: .top, spacing: 8) {
                        Capsule(style: .continuous)
                            .fill(accentColor.opacity(0.75))
                            .frame(width: 2.5)
                        inlineMarkdownText(content)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineSpacing(2.0)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                case .codeBlock(_, let language, let code):
                    MarkdownCodeBlockView(language: language, code: code)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }

    private func headingSize(for level: Int) -> CGFloat {
        switch level {
        case 1: return 15
        case 2: return 14
        default: return 13.5
        }
    }

    private func inlineMarkdownText(_ source: String) -> Text {
        do {
            var attr = try AttributedString(
                markdown: source,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )
            for run in attr.runs {
                if run.inlinePresentationIntent?.contains(.code) == true {
                    attr[run.range].font = .system(size: 12, weight: .regular, design: .monospaced)
                    attr[run.range].backgroundColor = Color.white.opacity(0.12)
                }
                if run.link != nil {
                    attr[run.range].foregroundColor = accentColor
                }
            }
            return Text(attr)
        } catch {
            return Text(source)
        }
    }
}

// MARK: - Code Block Card with 1-Click Copy

private struct MarkdownCodeBlockView: View {
    let language: String?
    let code: String

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text((language ?? "code").lowercased())
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.54))
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button(action: copyCode) {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5, weight: .medium))
                        Text(copied ? "Copied" : "Copy")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(copied ? GoogleGeminiPalette.green : .white.opacity(0.68))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copy code")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.05))

            Rectangle()
                .fill(Color.white.opacity(0.09))
                .frame(height: 0.5)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code.isEmpty ? " " : code)
                    .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineSpacing(2.5)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .background(shape.fill(Color.black.opacity(0.36)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.11), lineWidth: 0.5))
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
        }
    }

    private func copyCode() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(code, forType: .string)

        resetTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) {
            copied = true
        }
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                copied = false
            }
        }
    }
}
