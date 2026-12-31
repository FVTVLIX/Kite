import Foundation
import os

private let chatHistoryLogger = Logger(subsystem: "com.kiteapp.mac", category: "ChatHistoryStore")

private struct PersistedChatHistoryPayload: Codable {
    var version: Int = 1
    var messages: [KiteChatMessage]
}

/// Persists contextual Notch Chat messages locally using owner-only (`0600`) JSON.
@MainActor
public final class ChatHistoryStore {
    public static let maxStoredMessages = 40
    public let storageURL: URL

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.storageURL = appSupport
                .appendingPathComponent("Kite", isDirectory: true)
                .appendingPathComponent("chat_history.json")
        }
    }

    public func load() -> [KiteChatMessage] {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let payload = try decoder.decode(PersistedChatHistoryPayload.self, from: data)
            return Array(payload.messages.suffix(Self.maxStoredMessages))
        } catch {
            chatHistoryLogger.error("Failed to load chat history: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    public func save(_ messages: [KiteChatMessage]) {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let trimmed = Array(messages.suffix(Self.maxStoredMessages))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(PersistedChatHistoryPayload(messages: trimmed))
            try data.write(to: storageURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch {
            chatHistoryLogger.error("Failed to save chat history: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func clear() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: storageURL)
        } catch {
            chatHistoryLogger.error("Failed to clear chat history: \(error.localizedDescription, privacy: .public)")
        }
    }
}
