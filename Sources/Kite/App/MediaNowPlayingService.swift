import Foundation
import AppKit

public struct NowPlayingSnapshot: Equatable, Sendable {
    public let appName: String
    public let title: String
    public let artist: String
    public let album: String
    public let isPlaying: Bool

    public init(appName: String, title: String, artist: String, album: String, isPlaying: Bool) {
        self.appName = appName
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
    }
}

/// Lightweight, zero-dependency macOS Now Playing service for the native Notch Media tab.
/// Only queries running media players (Spotify / Apple Music) on demand — 0% CPU when tucked away.
@MainActor
public final class MediaNowPlayingService: ObservableObject {
    @Published public var snapshot: NowPlayingSnapshot?
    private var refreshTask: Task<Void, Never>?

    public init() {}

    public func refresh() {
        refreshTask?.cancel()
        refreshTask = Task.detached(priority: .utility) {
            let result = Self.fetchRunningPlayerSnapshot()
            await MainActor.run { [weak self] in
                self?.snapshot = result
            }
        }
    }

    public func performCommand(_ command: String) {
        let targetApp = snapshot?.appName
        Task.detached(priority: .userInitiated) {
            _ = try? await MacOSIntegrationTools.controlMedia(command: command, app: targetApp)
            try? await Task.sleep(nanoseconds: 220_000_000)
            let updated = Self.fetchRunningPlayerSnapshot()
            await MainActor.run { [weak self] in
                self?.snapshot = updated
            }
        }
    }

    public nonisolated static func parseDelimitedPlayerOutput(_ raw: String, appName: String) -> NowPlayingSnapshot? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let parts = cleaned.components(separatedBy: "|||")
        guard parts.count >= 4 else { return nil }
        let stateStr = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let album = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return NowPlayingSnapshot(
            appName: appName,
            title: title,
            artist: artist,
            album: album,
            isPlaying: stateStr == "playing"
        )
    }

    private nonisolated static func fetchRunningPlayerSnapshot() -> NowPlayingSnapshot? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.localizedName))
        let candidates: [(String, String)] = [
            ("Spotify", """
            tell application "Spotify"
                if player state is stopped then return ""
                set st to (player state as string)
                set tName to name of current track
                set tArtist to artist of current track
                set tAlbum to album of current track
                return st & "|||" & tName & "|||" & tArtist & "|||" & tAlbum
            end tell
            """),
            ("Music", """
            tell application "Music"
                if player state is stopped then return ""
                set st to (player state as string)
                set tName to name of current track
                set tArtist to artist of current track
                set tAlbum to album of current track
                return st & "|||" & tName & "|||" & tArtist & "|||" & tAlbum
            end tell
            """)
        ]

        var fallbackPaused: NowPlayingSnapshot?
        for (appName, script) in candidates where running.contains(appName) {
            if let out = runAppleScriptQuietly(script),
               let parsed = parseDelimitedPlayerOutput(out, appName: appName) {
                if parsed.isPlaying {
                    return parsed
                }
                if fallbackPaused == nil {
                    fallbackPaused = parsed
                }
            }
        }
        return fallbackPaused
    }

    private nonisolated static func runAppleScriptQuietly(_ source: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
