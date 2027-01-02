import Foundation
import AppKit

public struct NowPlayingSnapshot: Equatable, Sendable {
    public let appName: String
    public let title: String
    public let artist: String
    public let album: String
    public let isPlaying: Bool
    public let positionSeconds: Double
    public let durationSeconds: Double
    public let artworkURL: URL?
    public let artworkData: Data?

    public init(
        appName: String,
        title: String,
        artist: String,
        album: String,
        isPlaying: Bool,
        positionSeconds: Double = 0,
        durationSeconds: Double = 0,
        artworkURL: URL? = nil,
        artworkData: Data? = nil
    ) {
        self.appName = appName
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.positionSeconds = max(0, positionSeconds)
        self.durationSeconds = max(0, durationSeconds)
        self.artworkURL = artworkURL
        self.artworkData = artworkData
    }

    public var progress: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, positionSeconds / durationSeconds))
    }

    public var formattedPosition: String {
        Self.formatTime(positionSeconds)
    }

    public var formattedDuration: String {
        Self.formatTime(durationSeconds)
    }

    public static func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%d:%02d", mins, secs)
    }

    public func withArtworkData(_ data: Data?) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            appName: appName,
            title: title,
            artist: artist,
            album: album,
            isPlaying: isPlaying,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
            artworkURL: artworkURL,
            artworkData: data
        )
    }
}

/// Lightweight, zero-dependency macOS Now Playing service for the native Notch Media tab.
/// Only queries running media players (Spotify / Apple Music) on demand — 0% CPU when tucked away.
@MainActor
public final class MediaNowPlayingService: ObservableObject {
    @Published public var snapshot: NowPlayingSnapshot?
    private var refreshTask: Task<Void, Never>?
    private var artworkCache: [URL: Data] = [:]

    public init() {}

    public func refresh() {
        refreshTask?.cancel()
        refreshTask = Task.detached(priority: .utility) {
            let result = Self.fetchRunningPlayerSnapshot()
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard let result else {
                    self.snapshot = nil
                    return
                }
                if let url = result.artworkURL, let cached = self.artworkCache[url] {
                    self.snapshot = result.withArtworkData(cached)
                } else {
                    self.snapshot = result
                    if let url = result.artworkURL {
                        self.fetchArtwork(from: url, matchingTrack: result.title)
                    }
                }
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
                guard let self else { return }
                guard let updated else {
                    self.snapshot = nil
                    return
                }
                if let url = updated.artworkURL, let cached = self.artworkCache[url] {
                    self.snapshot = updated.withArtworkData(cached)
                } else {
                    self.snapshot = updated
                    if let url = updated.artworkURL {
                        self.fetchArtwork(from: url, matchingTrack: updated.title)
                    }
                }
            }
        }
    }

    private func fetchArtwork(from url: URL, matchingTrack title: String) {
        Task.detached(priority: .utility) {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty,
                  data.count <= 2_500_000 else {
                return
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.artworkCache.count >= 24 {
                    self.artworkCache.removeAll()
                }
                self.artworkCache[url] = data
                if let current = self.snapshot, current.title == title, current.artworkURL == url {
                    self.snapshot = current.withArtworkData(data)
                }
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

        var position: Double = 0
        var duration: Double = 0
        var artworkURL: URL?

        if parts.count >= 6 {
            position = Double(parts[4].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            var rawDuration = Double(parts[5].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            // Spotify returns duration in milliseconds
            if appName.lowercased() == "spotify" && rawDuration > 10_000 {
                rawDuration /= 1000.0
            }
            duration = rawDuration
        }
        if parts.count >= 7 {
            let urlStr = parts[6].trimmingCharacters(in: .whitespacesAndNewlines)
            if !urlStr.isEmpty,
               let parsedURL = URL(string: urlStr),
               parsedURL.scheme?.lowercased() == "https" || parsedURL.scheme?.lowercased() == "http" {
                artworkURL = parsedURL
            }
        }

        return NowPlayingSnapshot(
            appName: appName,
            title: title,
            artist: artist,
            album: album,
            isPlaying: stateStr == "playing",
            positionSeconds: position,
            durationSeconds: duration,
            artworkURL: artworkURL,
            artworkData: nil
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
                set tPos to (player position as string)
                set tDur to (duration of current track as string)
                set tArt to ""
                try
                    set tArt to (artwork url of current track as string)
                end try
                return st & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tPos & "|||" & tDur & "|||" & tArt
            end tell
            """),
            ("Music", """
            tell application "Music"
                if player state is stopped then return ""
                set st to (player state as string)
                set tName to name of current track
                set tArtist to artist of current track
                set tAlbum to album of current track
                set tPos to (player position as string)
                set tDur to (duration of current track as string)
                return st & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tPos & "|||" & tDur & "|||"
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
