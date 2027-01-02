import Foundation
import AppKit
import CoreGraphics
import Vision

public enum VisionOCRError: LocalizedError {
    case invalidImage
    case noTextFound

    public var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "Could not decode image for text recognition."
        case .noTextFound:
            return "No readable text found in image."
        }
    }
}

/// Instant, offline on-device OCR powered by Apple's native Vision framework (zero API tokens).
public enum VisionOCRService {
    public static func extractText(from cgImage: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])

            let lines = (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            let combined = lines.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !combined.isEmpty else {
                throw VisionOCRError.noTextFound
            }
            return combined
        }.value
    }

    public static func extractText(from imageData: Data) async throws -> String {
        guard let image = NSImage(data: imageData) else {
            throw VisionOCRError.invalidImage
        }
        var proposed = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            throw VisionOCRError.invalidImage
        }
        return try await extractText(from: cgImage)
    }

    public static func extractText(from fileURL: URL) async throws -> String {
        guard let image = NSImage(contentsOf: fileURL) else {
            throw VisionOCRError.invalidImage
        }
        var proposed = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            throw VisionOCRError.invalidImage
        }
        return try await extractText(from: cgImage)
    }
}
