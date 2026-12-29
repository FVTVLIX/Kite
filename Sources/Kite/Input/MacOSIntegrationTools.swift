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

    // MARK: - Spotify / Apple Music Playback Control

    public static func controlMedia(command: String, app: String? = nil) async throws -> String {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetApp: String = await MainActor.run {
            if let explicit = app?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return explicit.lowercased().contains("music") ? "Music" : "Spotify"
            }
            let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
            if running.contains("com.spotify.client") { return "Spotify" }
            if running.contains("com.apple.music") { return "Music" }
            return "Spotify"
        }

        let safeApp = escapeAppleScript(targetApp)
        let body: String
        switch cmd {
        case "play":
            body = "play"
        case "pause":
            body = "pause"
        case "toggle", "playpause", "play_pause":
            body = "playpause"
        case "next", "skip":
            body = "next track"
        case "previous", "prev", "back":
            body = "previous track"
        case "status", "now_playing", "current":
            let statusScript = """
            tell application "\(safeApp)"
                if player state is playing then
                    set tName to name of current track
                    set tArtist to artist of current track
                    return "Playing: " & tName & " — " & tArtist
                else
                    return "\(safeApp) is paused."
                end if
            end tell
            """
            return try await runAppleScript(statusScript)
        default:
            body = "playpause"
        }

        let script = """
        tell application "\(safeApp)"
            \(body)
        end tell
        """
        _ = try await runAppleScript(script)
        return "\(targetApp): \(cmd)."
    }

    // MARK: - Apple Messages Draft (Never auto-sends — opens compose window for user review!)

    public static func draftMessage(recipient: String, body: String) async throws -> String {
        let cleanRecipient = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)

        var comps = URLComponents()
        comps.scheme = "sms"
        comps.path = cleanRecipient
        if !cleanBody.isEmpty {
            comps.queryItems = [URLQueryItem(name: "body", value: cleanBody)]
        }

        if let url = comps.url {
            await MainActor.run {
                _ = NSWorkspace.shared.open(url)
            }
            return cleanRecipient.isEmpty
                ? "Opened Messages draft for your review."
                : "Opened Messages draft to \(cleanRecipient) (not sent)."
        }

        await MainActor.run {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            task.arguments = ["-a", "Messages"]
            try? task.run()
        }
        return "Opened Messages."
    }

    // MARK: - Browser Tab Inspection & Control (Safari / Chrome / Arc / Brave / Edge)

    public static func browserTabs(action: String, url: String? = nil) async throws -> String {
        let act = action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if act == "new_tab" || act == "open" {
            if let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                let normalized = raw.contains("://") ? raw : "https://\(raw)"
                if let parsed = URL(string: normalized) {
                    await MainActor.run { _ = NSWorkspace.shared.open(parsed) }
                    return "Opened new browser tab: \(normalized)"
                }
            }
        }

        let detectedBrowser: String = await MainActor.run {
            let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
            if running.contains("com.apple.safari") { return "Safari" }
            if running.contains("com.google.chrome") { return "Google Chrome" }
            if running.contains("company.thebrowser.browser") { return "Arc" }
            if running.contains("com.brave.browser") { return "Brave Browser" }
            if running.contains("com.microsoft.edgemac") { return "Microsoft Edge" }
            return "Safari"
        }

        if act == "close_tab" {
            let script = detectedBrowser == "Safari"
                ? #"tell application "Safari" to close current tab of front window"#
                : #"tell application "\#(escapeAppleScript(detectedBrowser))" to close active tab of front window"#
            _ = try await runAppleScript(script)
            return "Closed current tab in \(detectedBrowser)."
        }

        // Default: list open tabs in the front window (sanitized URLs!)
        let listScript: String
        if detectedBrowser == "Safari" {
            listScript = """
            tell application "Safari"
                set outLines to {}
                if (count of windows) > 0 then
                    repeat with t in (tabs of front window)
                        set end of outLines to (name of t as text) & " | " & (URL of t as text)
                    end repeat
                end if
                set AppleScript's text item delimiters to linefeed
                return outLines as text
            end tell
            """
        } else {
            let safeBrowser = escapeAppleScript(detectedBrowser)
            listScript = """
            tell application "\(safeBrowser)"
                set outLines to {}
                if (count of windows) > 0 then
                    repeat with t in (tabs of front window)
                        set end of outLines to (title of t as text) & " | " & (URL of t as text)
                    end repeat
                end if
                set AppleScript's text item delimiters to linefeed
                return outLines as text
            end tell
            """
        }

        let rawOutput = try await runAppleScript(listScript)
        let sanitizedLines = rawOutput
            .split(separator: "\n")
            .prefix(15)
            .map { line -> String in
                let parts = line.components(separatedBy: " | ")
                guard parts.count >= 2 else { return String(line) }
                let cleanURL = BrowserContextService.sanitizeURLString(parts[1]) ?? parts[1]
                return "\(parts[0]) — \(cleanURL)"
            }
        return sanitizedLines.isEmpty
            ? "No open tabs found in \(detectedBrowser)."
            : "\(detectedBrowser) tabs:\n" + sanitizedLines.joined(separator: "\n")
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
