import Foundation
import os

private let memoryLogger = Logger(subsystem: "com.kiteapp.mac", category: "MemoryStore")

// MARK: - Local Memory & Saved Workflow Models

public struct KiteMemoryItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var content: String
    public var category: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        content: String,
        category: String = "general",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        self.category = category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "general" : category
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct KiteWorkflow: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var trigger: String
    public var instructions: String
    public var preferredMode: KiteMode
    public var hotkeyDigit: Int? // Optional 1...9 -> binds ⌥1...⌥9 globally!
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        trigger: String,
        instructions: String,
        preferredMode: KiteMode = .auto,
        hotkeyDigit: Int? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.trigger = Self.normalizeTrigger(trigger)
        self.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        self.preferredMode = preferredMode
        self.hotkeyDigit = hotkeyDigit.flatMap { (1...9).contains($0) ? $0 : nil }
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        trigger = Self.normalizeTrigger(try c.decode(String.self, forKey: .trigger))
        instructions = try c.decode(String.self, forKey: .instructions)
        preferredMode = (try? c.decodeIfPresent(KiteMode.self, forKey: .preferredMode)) ?? .auto
        let rawDigit = try c.decodeIfPresent(Int.self, forKey: .hotkeyDigit)
        hotkeyDigit = rawDigit.flatMap { (1...9).contains($0) ? $0 : nil }
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    public static func normalizeTrigger(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while cleaned.hasPrefix("/") {
            cleaned.removeFirst()
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct PersistedMemoryPayload: Codable {
    var version: Int = 1
    var memories: [KiteMemoryItem]
    var workflows: [KiteWorkflow]
}

// MARK: - Private Local Persistence Store (Owner-Only 0600 JSON)

@MainActor
public final class MemoryAndWorkflowStore: ObservableObject {
    @Published public private(set) var memories: [KiteMemoryItem] = []
    @Published public private(set) var workflows: [KiteWorkflow] = []

    public let storageURL: URL

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.storageURL = appSupport
                .appendingPathComponent("Kite", isDirectory: true)
                .appendingPathComponent("memory_and_workflows.json")
        }
        load()
    }

    // MARK: - Default Starter Workflows

    public static var starterWorkflows: [KiteWorkflow] {
        [
            KiteWorkflow(
                name: "Polish Writing",
                trigger: "polish",
                instructions: "Rewrite the selected text in my active app to be clearer, sharper, and more natural while preserving my intent and tone, then insert it in place.",
                preferredMode: .auto
            ),
            KiteWorkflow(
                name: "Save Screen Note",
                trigger: "save note",
                instructions: "Summarize the key points from what I am looking at (or my selected text) into clean, concise bullet points and save them as a new Apple Note.",
                preferredMode: .auto
            ),
            KiteWorkflow(
                name: "Extract Action Items",
                trigger: "action items",
                instructions: "Identify any concrete follow-up tasks or deadlines visible on my screen and add the most important one to Apple Reminders.",
                preferredMode: .auto
            )
        ]
    }

    // MARK: - Memory CRUD

    @discardableResult
    public func addMemory(content: String, category: String = "general") -> KiteMemoryItem? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Deduplicate case-insensitively by updating existing matching memory
        if let idx = memories.firstIndex(where: { $0.content.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            memories[idx].content = trimmed
            memories[idx].category = category.isEmpty ? memories[idx].category : category
            memories[idx].updatedAt = Date()
            save()
            return memories[idx]
        }

        let item = KiteMemoryItem(content: trimmed, category: category)
        memories.insert(item, at: 0)
        if memories.count > 100 {
            memories = Array(memories.prefix(100))
        }
        save()
        return item
    }

    public func deleteMemory(id: UUID) {
        memories.removeAll { $0.id == id }
        save()
    }

    /// Removes all memories matching `query` (case-insensitive substring or keyword overlap). Returns number removed.
    @discardableResult
    public func forgetMemories(matching query: String) -> Int {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return 0 }

        let before = memories.count
        let tokens = needle.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 }

        memories.removeAll { item in
            let hay = "\(item.category) \(item.content)".lowercased()
            if hay.contains(needle) { return true }
            if !tokens.isEmpty && tokens.allSatisfy({ hay.contains($0) }) { return true }
            return false
        }

        let removed = before - memories.count
        if removed > 0 {
            save()
        }
        return removed
    }

    public func clearAllMemories() {
        memories.removeAll()
        save()
    }

    // MARK: - Workflow CRUD

    @discardableResult
    public func upsertWorkflow(
        name: String,
        trigger: String,
        instructions: String,
        preferredMode: KiteMode = .auto,
        hotkeyDigit: Int? = nil
    ) -> KiteWorkflow? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTrigger = KiteWorkflow.normalizeTrigger(trigger.isEmpty ? cleanName : trigger)
        let cleanInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanTrigger.isEmpty, !cleanInstructions.isEmpty else { return nil }

        let validDigit = hotkeyDigit.flatMap { (1...9).contains($0) ? $0 : nil }
        if let validDigit {
            // Keep each ⌥1..⌥9 shortcut uniquely bound to one workflow
            for i in workflows.indices where workflows[i].hotkeyDigit == validDigit {
                workflows[i].hotkeyDigit = nil
            }
        }

        if let idx = workflows.firstIndex(where: { $0.trigger == cleanTrigger }) {
            workflows[idx].name = cleanName
            workflows[idx].instructions = cleanInstructions
            workflows[idx].preferredMode = preferredMode
            if hotkeyDigit != nil {
                workflows[idx].hotkeyDigit = validDigit
            }
            save()
            return workflows[idx]
        }

        let wf = KiteWorkflow(
            name: cleanName,
            trigger: cleanTrigger,
            instructions: cleanInstructions,
            preferredMode: preferredMode,
            hotkeyDigit: validDigit
        )
        workflows.insert(wf, at: 0)
        save()
        return wf
    }

    public func setWorkflowHotkey(id: UUID, digit: Int?) {
        let validDigit = digit.flatMap { (1...9).contains($0) ? $0 : nil }
        if let validDigit {
            for i in workflows.indices where workflows[i].hotkeyDigit == validDigit && workflows[i].id != id {
                workflows[i].hotkeyDigit = nil
            }
        }
        if let idx = workflows.firstIndex(where: { $0.id == id }) {
            workflows[idx].hotkeyDigit = validDigit
            save()
        }
    }

    public func workflow(forHotkeyDigit digit: Int) -> KiteWorkflow? {
        workflows.first(where: { $0.hotkeyDigit == digit })
    }

    public func deleteWorkflow(id: UUID) {
        workflows.removeAll { $0.id == id }
        save()
    }

    public func resetStarterWorkflows() {
        for starter in Self.starterWorkflows {
            if !workflows.contains(where: { $0.trigger == starter.trigger }) {
                workflows.append(starter)
            }
        }
        save()
    }

    // MARK: - Trigger Matching & Prompt Formatting (Pure Static Helpers)

    public struct WorkflowMatch: Equatable, Sendable {
        public let workflow: KiteWorkflow
        public let expandedGoal: String
    }

    /// Matches user input against saved workflows by:
    /// - Exact trigger (`"polish"`, `"/polish"`)
    /// - Trigger + extra context (`"/polish make it friendlier"`, `"polish: make it shorter"`)
    public static func matchWorkflow(for rawInput: String, in workflows: [KiteWorkflow]) -> WorkflowMatch? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let hasLeadingSlash = trimmed.hasPrefix("/")
        let normalizedInput = hasLeadingSlash
            ? String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            : trimmed
        let lowered = normalizedInput.lowercased()

        // Sort longest trigger first so multi-word triggers like "save note" beat shorter prefixes
        let sorted = workflows.sorted { $0.trigger.count > $1.trigger.count }
        for wf in sorted {
            let trig = wf.trigger
            guard !trig.isEmpty else { continue }

            // 1. Exact match ("polish" or "/polish")
            if lowered == trig {
                let goal = wf.instructions.replacingOccurrences(of: "{input}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return WorkflowMatch(workflow: wf, expandedGoal: goal)
            }

            // 2. Prefix with delimiter ("/polish ...", "polish: ...", or "run <trigger> ...")
            let extraText: String?
            if hasLeadingSlash, lowered.hasPrefix(trig + " ") {
                extraText = String(normalizedInput.dropFirst(trig.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if lowered.hasPrefix(trig + ":") {
                extraText = String(normalizedInput.dropFirst(trig.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if lowered == "run \(trig)" {
                extraText = ""
            } else if lowered.hasPrefix("run \(trig) ") {
                extraText = String(normalizedInput.dropFirst(4 + trig.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                extraText = nil
            }

            if let extraText {
                let expanded: String
                if wf.instructions.contains("{input}") {
                    expanded = wf.instructions.replacingOccurrences(of: "{input}", with: extraText)
                } else if extraText.isEmpty {
                    expanded = wf.instructions
                } else {
                    expanded = "\(wf.instructions)\nAdditional user context: \(extraText)"
                }
                return WorkflowMatch(workflow: wf, expandedGoal: expanded.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return nil
    }

    public static func formatMemoryPromptSection(memories: [KiteMemoryItem], maxItems: Int = 20) -> String {
        guard !memories.isEmpty else { return "" }
        let slice = memories.prefix(maxItems)
        var lines = ["[Saved User Memory (Local Preferences & Facts)]"]
        for item in slice {
            lines.append("- [\(item.category)] \(item.content)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Disk Persistence

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            memories = []
            workflows = Self.starterWorkflows
            save()
            return
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let payload = try decoder.decode(PersistedMemoryPayload.self, from: data)
            memories = payload.memories
            workflows = payload.workflows
        } catch {
            memoryLogger.error("Failed to load local memory store: \(error.localizedDescription, privacy: .public)")
            memories = []
            workflows = Self.starterWorkflows
        }
    }

    private func save() {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let payload = PersistedMemoryPayload(memories: memories, workflows: workflows)
            let data = try encoder.encode(payload)
            try data.write(to: storageURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch {
            memoryLogger.error("Failed to save local memory store: \(error.localizedDescription, privacy: .public)")
        }
    }
}
