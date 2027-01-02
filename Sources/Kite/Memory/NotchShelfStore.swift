import Foundation
import AppKit
import UniformTypeIdentifiers
import os

private let shelfLogger = Logger(subsystem: "com.kiteapp.mac", category: "NotchShelfStore")

// MARK: - Shelf Item Model

public struct ShelfItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let fileURL: URL
    public let isImage: Bool
    public let fileSizeBytes: Int64
    public let addedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        fileURL: URL,
        isImage: Bool,
        fileSizeBytes: Int64,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.fileURL = fileURL
        self.isImage = isImage
        self.fileSizeBytes = fileSizeBytes
        self.addedAt = addedAt
    }

    public var existsOnDisk: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    public var formattedSize: String {
        guard fileSizeBytes > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    public var systemImage: String {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), isDir.boolValue {
            return "folder"
        }
        let ext = fileURL.pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "heic", "webp", "gif", "tiff", "bmp":
            return "photo"
        case "pdf":
            return "doc.richtext"
        case "swift", "py", "js", "ts", "tsx", "jsx", "json", "md", "txt", "yaml", "yml", "xml", "html", "css", "sh":
            return "doc.text"
        default:
            return "doc"
        }
    }
}

private struct PersistedShelfPayload: Codable {
    var version: Int = 1
    var items: [ShelfItem]
}

// MARK: - Persistent Local File Shelf Store (0600 Owner-Only JSON)

@MainActor
public final class NotchShelfStore: ObservableObject {
    @Published public private(set) var items: [ShelfItem] = []

    public static let maxItems = 12
    public let storageURL: URL
    public let managedCopiesDirectory: URL

    public init(storageURL: URL? = nil, managedCopiesDirectory: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.storageURL = appSupport
                .appendingPathComponent("Kite", isDirectory: true)
                .appendingPathComponent("file_shelf.json")
        }

        if let managedCopiesDirectory {
            self.managedCopiesDirectory = managedCopiesDirectory
        } else {
            self.managedCopiesDirectory = self.storageURL
                .deletingLastPathComponent()
                .appendingPathComponent("ShelfFiles", isDirectory: true)
        }

        self.items = loadFromDisk()
        pruneMissingFiles()
    }

    @discardableResult
    public func addFiles(_ urls: [URL]) -> Int {
        var addedCount = 0
        let fm = FileManager.default

        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            guard fm.fileExists(atPath: url.path) else { continue }

            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true

            // Deduplicate by standardized path so re-dropping bumps to the top
            items.removeAll { $0.fileURL.standardizedFileURL == url }

            let item = ShelfItem(
                name: url.lastPathComponent,
                fileURL: url,
                isImage: isImage,
                fileSizeBytes: sizeBytes,
                addedAt: Date()
            )
            items.insert(item, at: 0)
            addedCount += 1
        }

        if items.count > Self.maxItems {
            let evicted = Array(items.dropFirst(Self.maxItems))
            items = Array(items.prefix(Self.maxItems))
            for evictedItem in evicted {
                deleteManagedFileIfOwned(evictedItem.fileURL)
            }
        }

        if addedCount > 0 {
            saveToDisk()
        }
        return addedCount
    }

    @discardableResult
    public func addImage(_ image: NSImage, name: String? = nil) -> ShelfItem? {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }

        let fm = FileManager.default
        do {
            try fm.createDirectory(at: managedCopiesDirectory, withIntermediateDirectories: true)
            let rawName = (name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? "Screenshot-\(Int(Date().timeIntervalSince1970)).png"
            let baseURL = URL(fileURLWithPath: rawName)
            let stem = baseURL.deletingPathExtension().lastPathComponent
            let ext = baseURL.pathExtension.isEmpty ? "png" : baseURL.pathExtension.lowercased()
            let finalExt = (ext == "jpg" || ext == "jpeg") ? "png" : ext
            let uniqueName = "\(stem)-\(UUID().uuidString.prefix(6)).\(finalExt)"
            let destURL = managedCopiesDirectory.appendingPathComponent(uniqueName).standardizedFileURL

            try pngData.write(to: destURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destURL.path)

            if addFiles([destURL]) > 0 {
                return items.first { $0.fileURL.standardizedFileURL == destURL }
            }
            return nil
        } catch {
            shelfLogger.error("Failed to save shelf image: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    public func remove(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: index)
        deleteManagedFileIfOwned(removed.fileURL)
        saveToDisk()
    }

    public func clearAll() {
        for item in items {
            deleteManagedFileIfOwned(item.fileURL)
        }
        items.removeAll()
        if FileManager.default.fileExists(atPath: storageURL.path) {
            try? FileManager.default.removeItem(at: storageURL)
        }
    }

    public func pruneMissingFiles() {
        let before = items.count
        items.removeAll { !$0.existsOnDisk }
        if items.count != before {
            saveToDisk()
        }
    }

    private func deleteManagedFileIfOwned(_ url: URL) {
        let managedPrefix = managedCopiesDirectory.standardizedFileURL.path + "/"
        let targetPath = url.standardizedFileURL.path
        guard targetPath.hasPrefix(managedPrefix) else { return }
        if FileManager.default.fileExists(atPath: targetPath) {
            try? FileManager.default.removeItem(atPath: targetPath)
        }
    }

    private func loadFromDisk() -> [ShelfItem] {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let payload = try decoder.decode(PersistedShelfPayload.self, from: data)
            return Array(payload.items.prefix(Self.maxItems))
        } catch {
            shelfLogger.error("Failed to load file shelf: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func saveToDisk() {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(PersistedShelfPayload(items: items))
            try data.write(to: storageURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch {
            shelfLogger.error("Failed to save file shelf: \(error.localizedDescription, privacy: .public)")
        }
    }
}
