import Foundation
import os

private let chatHistoryLogger = Logger(subsystem: "com.kiteapp.mac", category: "ChatHistoryStore")

private struct PersistedChatHistoryPayload: Codable {
    var version: Int = 2
    var messages: [KiteChatMessage] = []
    var activeThreadID: UUID? = nil
    var threads: [KiteChatThread]? = nil
}

/// Persists contextual Notch Chat threads locally using owner-only (`0600`) JSON,
/// with automatic migration from single-thread v1 history files.
@MainActor
public final class ChatHistoryStore {
    public static let maxStoredMessages = 40
    public static let maxStoredThreads = 30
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

    public func loadThreads() -> (threads: [KiteChatThread], activeThreadID: UUID?) {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            return ([], nil)
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let payload = try decoder.decode(PersistedChatHistoryPayload.self, from: data)

            if let existingThreads = payload.threads {
                let trimmed = existingThreads
                    .prefix(Self.maxStoredThreads)
                    .map { thread -> KiteChatThread in
                        var copy = thread
                        copy.messages = Array(thread.messages.suffix(Self.maxStoredMessages))
                        return copy
                    }
                let activeID = payload.activeThreadID.flatMap { id in
                    trimmed.contains(where: { $0.id == id }) ? id : nil
                } ?? trimmed.first?.id
                return (trimmed, activeID)
            }

            if !payload.messages.isEmpty {
                let migratedMessages = Array(payload.messages.suffix(Self.maxStoredMessages))
                let migrated = KiteChatThread(
                    title: KiteChatThread.suggestedTitle(from: migratedMessages),
                    messages: migratedMessages,
                    createdAt: migratedMessages.first?.timestamp ?? Date(),
                    updatedAt: migratedMessages.last?.timestamp ?? Date()
                )
                return ([migrated], migrated.id)
            }

            return ([], nil)
        } catch {
            chatHistoryLogger.error("Failed to load chat threads: \(error.localizedDescription, privacy: .public)")
            return ([], nil)
        }
    }

    public func saveThreads(_ threads: [KiteChatThread], activeThreadID: UUID?) {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let trimmed = Array(threads.prefix(Self.maxStoredThreads)).map { thread -> KiteChatThread in
                var copy = thread
                copy.messages = Array(thread.messages.suffix(Self.maxStoredMessages))
                return copy
            }
            let activeMessages = activeThreadID
                .flatMap { id in trimmed.first(where: { $0.id == id })?.messages }
                ?? trimmed.first?.messages
                ?? []
            let payload = PersistedChatHistoryPayload(
                version: 2,
                messages: activeMessages,
                activeThreadID: activeThreadID,
                threads: trimmed
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(payload)
            try data.write(to: storageURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch {
            chatHistoryLogger.error("Failed to save chat threads: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Legacy Single-Thread Compatibility API

    public func load() -> [KiteChatMessage] {
        let loaded = loadThreads()
        if let activeID = loaded.activeThreadID,
           let active = loaded.threads.first(where: { $0.id == activeID }) {
            return active.messages
        }
        return loaded.threads.first?.messages ?? []
    }

    public func save(_ messages: [KiteChatMessage]) {
        let trimmed = Array(messages.suffix(Self.maxStoredMessages))
        guard !trimmed.isEmpty else {
            clear()
            return
        }
        let thread = KiteChatThread(
            title: KiteChatThread.suggestedTitle(from: trimmed),
            messages: trimmed,
            createdAt: trimmed.first?.timestamp ?? Date(),
            updatedAt: trimmed.last?.timestamp ?? Date()
        )
        saveThreads([thread], activeThreadID: thread.id)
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
