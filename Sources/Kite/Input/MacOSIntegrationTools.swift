import Foundation
import AppKit

public enum MacOSIntegrationError: LocalizedError {
    case appleScriptFailed(String)
    case shortcutFailed(String)
    case invalidPath(String)

    public var errorDescription: String? {
        switch self {
        case .appleScriptFailed(let detail):
            return "macOS app automation failed: \(detail)"
        case .shortcutFailed(let detail):
            return "Apple Shortcut failed: \(detail)"
        case .invalidPath(let path):
            return "Path not found: \(path)"
        }
    }
}

/// Native macOS system & app integrations executed directly via AppleScript / Shortcuts / NSWorkspace
/// so Gemini can complete Notes, Reminders, Calendar, Mail drafts, Finder, and Shortcuts workflows in milliseconds.
public enum MacOSIntegrationTools {

    /// Escapes arbitrary strings safely for AppleScript double-quoted string literals.
    public static func escapeAppleScript(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\n")
    }

    /// Expands `~` and resolves common user paths safely.
    public static func expandPath(_ rawPath: String) -> URL {
        let expanded = (rawPath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded)
    }

    // MARK: - Apple Notes

    public static func createNote(title: String, body: String, folder: String? = nil) async throws -> String {
        let safeTitle = escapeAppleScript(title)
        let htmlBody = escapeAppleScript("<h1>\(title)</h1><p>\(body.replacingOccurrences(of: "\n", with: "<br>"))</p>")
        let targetClause: String
        if let folder, !folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let safeFolder = escapeAppleScript(folder)
            targetClause = "folder \"\(safeFolder)\""
        } else {
            targetClause = "default account"
        }
        let script = """
        tell application "Notes"
            make new note at \(targetClause) with properties {name:"\(safeTitle)", body:"\(htmlBody)"}
        end tell
        """
        _ = try await runAppleScript(script)
        return "Created note \"\(title)\" in Apple Notes."
    }

    // MARK: - Apple Reminders

    public static func createReminder(title: String, notes: String? = nil, listName: String? = nil) async throws -> String {
        let safeTitle = escapeAppleScript(title)
        var props = ["name:\"\(safeTitle)\""]
        if let notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            props.append("body:\"\(escapeAppleScript(notes))\"")
        }
        let targetClause: String
        if let listName, !listName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            targetClause = "list \"\(escapeAppleScript(listName))\""
        } else {
            targetClause = "default list"
        }
        let script = """
        tell application "Reminders"
            make new reminder at \(targetClause) with properties {\(props.joined(separator: ", "))}
        end tell
        """
        _ = try await runAppleScript(script)
        return "Added reminder \"\(title)\" in Apple Reminders."
    }

    // MARK: - Apple Calendar

    public static func createCalendarEvent(
        title: String,
        startISO: String,
        endISO: String? = nil,
        notes: String? = nil
    ) async throws -> String {
        let startDate = parseFlexibleDate(startISO) ?? Date().addingTimeInterval(3600)
        let endDate = endISO.flatMap(parseFlexibleDate) ?? startDate.addingTimeInterval(3600)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMMM d, yyyy h:mm:ss a"
        let startStr = escapeAppleScript(formatter.string(from: startDate))
        let endStr = escapeAppleScript(formatter.string(from: endDate))
        let safeTitle = escapeAppleScript(title)
        let safeNotes = escapeAppleScript(notes ?? "")

        let script = """
        set startDate to date "\(startStr)"
        set endDate to date "\(endStr)"
        tell application "Calendar"
            set targetCal to first calendar whose writable is true
            tell targetCal
                make new event with properties {summary:"\(safeTitle)", start date:startDate, end date:endDate, description:"\(safeNotes)"}
            end tell
        end tell
        """
        _ = try await runAppleScript(script)
        return "Scheduled \"\(title)\" in Apple Calendar."
    }

    // MARK: - Apple Mail Draft (Never auto-sends — opens visible draft for user review!)

    public static func draftEmail(to: String, subject: String, body: String) async throws -> String {
        let safeTo = escapeAppleScript(to)
        let safeSubject = escapeAppleScript(subject)
        let safeBody = escapeAppleScript(body)
        let recipientBlock = to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "make new to recipient at end of to recipients with properties {address:\"\(safeTo)\"}"

        let script = """
        tell application "Mail"
            set newMsg to make new outgoing message with properties {subject:"\(safeSubject)", content:"\(safeBody)", visible:true}
            tell newMsg
                \(recipientBlock)
            end tell
            activate
        end tell
        """
        _ = try await runAppleScript(script)
        return to.isEmpty ? "Opened Mail draft \"\(subject)\"." : "Opened Mail draft to \(to)."
    }

    // MARK: - Finder

    public static func revealInFinder(path: String) async throws -> String {
        let url = expandPath(path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw MacOSIntegrationError.invalidPath(url.path)
        }
        await MainActor.run {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                _ = NSWorkspace.shared.open(url)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        return "Opened \(url.lastPathComponent) in Finder."
    }

    // MARK: - Apple Shortcuts

    public static func runShortcut(name: String, input: String? = nil) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                proc.arguments = ["run", name]

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                if let input, !input.isEmpty {
                    let inPipe = Pipe()
                    proc.standardInput = inPipe
                    if let data = input.data(using: .utf8) {
                        inPipe.fileHandleForWriting.write(data)
                    }
                    try? inPipe.fileHandleForWriting.close()
                }

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if proc.terminationStatus == 0 {
                        continuation.resume(returning: out.isEmpty ? "Ran shortcut \"\(name)\"." : out)
                    } else {
                        continuation.resume(throwing: MacOSIntegrationError.shortcutFailed(err.isEmpty ? "exit \(proc.terminationStatus)" : err))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Helpers

    public static func parseFlexibleDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: trimmed) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return d }

        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd"
        ]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) { return d }
        }
        return nil
    }

    private static func runAppleScript(_ source: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", source]

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if proc.terminationStatus == 0 {
                        continuation.resume(returning: out)
                    } else {
                        continuation.resume(throwing: MacOSIntegrationError.appleScriptFailed(err.isEmpty ? "exit \(proc.terminationStatus)" : err))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
