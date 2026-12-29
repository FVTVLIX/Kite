import Foundation
import AppKit
import CoreGraphics
import ScreenCaptureKit
import ApplicationServices
import UniformTypeIdentifiers
import ImageIO
import os

private let captureLogger = Logger(subsystem: "com.kiteapp.mac", category: "ScreenCapture")

public enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case noDisplayAvailable
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required. Enable Kite in System Settings → Privacy & Security → Screen Recording."
        case .noDisplayAvailable:
            return "No active display found to capture."
        case .encodingFailed:
            return "Failed to encode screenshot as JPEG."
        }
    }
}

/// Captures crisp desktop screenshots via ScreenCaptureKit, excludes Kite's own overlays,
/// blacks out sensitive password-manager windows, and reads active app metadata via Accessibility.
public final class ScreenContextService: @unchecked Sendable {
    private var liveTimer: Task<Void, Never>?

    public init() {}

    public static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    // MARK: - On-Demand Snapshot

    public func captureSnapshot(
        settings: AppSettings,
        preferredApp: NSRunningApplication? = nil,
        overrideCursorPoint: NormalizedPoint? = nil,
        highlightRegion: NormalizedRect? = nil,
        maxDimension: CGFloat = 1440,
        jpegQuality: CGFloat = 0.72
    ) async throws -> ScreenContextSnapshot {
        captureLogger.info("Starting ScreenCaptureKit snapshot")
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            captureLogger.error("SCShareableContent failed: \(error.localizedDescription, privacy: .public)")
            throw ScreenCaptureError.permissionDenied
        }

        // Safely read AppKit screen & mouse info on MainActor
        let (targetDisplayID, backingScale, liveCursorNorm): (UInt32?, CGFloat, NormalizedPoint?) = await MainActor.run {
            let mouseLocation = NSEvent.mouseLocation
            let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
            let displayID = (targetScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            var norm: NormalizedPoint?
            if let frame = targetScreen?.frame, frame.width > 0, frame.height > 0 {
                let nx = Double((mouseLocation.x - frame.origin.x) / frame.width) * 1000.0
                let ny = Double(1.0 - ((mouseLocation.y - frame.origin.y) / frame.height)) * 1000.0
                norm = NormalizedPoint(x: nx, y: ny)
            }
            return (displayID, targetScreen?.backingScaleFactor ?? 2.0, norm)
        }
        let cursorNorm = overrideCursorPoint ?? liveCursorNorm

        guard let display = content.displays.first(where: { $0.displayID == targetDisplayID }) ?? content.displays.first else {
            throw ScreenCaptureError.noDisplayAvailable
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedWindows = content.windows.filter { window in
            window.owningApplication?.processID == ownPID
        }

        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        let config = SCStreamConfiguration()

        let displayBounds = display.frame
        let scale = backingScale
        let rawWidth = displayBounds.width
        let rawHeight = displayBounds.height
        let ratio = min(1.0, maxDimension / max(rawWidth, rawHeight))

        config.width = max(1, Int((rawWidth * ratio).rounded()))
        config.height = max(1, Int((rawHeight * ratio).rounded()))
        config.showsCursor = true
        config.capturesAudio = false

        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        captureLogger.info("Captured display \(cgImage.width)x\(cgImage.height)")

        // Privacy Shield: black out any visible sensitive windows (password managers)
        let sensitiveSet = Set(settings.redactedBundleIDs.map { $0.lowercased() })
        let sensitiveWindows = settings.blackoutSensitiveApps
            ? content.windows.filter { win in
                guard win.isOnScreen,
                      let bundleID = win.owningApplication?.bundleIdentifier.lowercased() else {
                    return false
                }
                return sensitiveSet.contains(bundleID) && win.frame.intersects(displayBounds)
            }
            : []

        var finalImage: CGImage
        if !sensitiveWindows.isEmpty {
            finalImage = Self.redactRegions(
                in: cgImage,
                displayBounds: displayBounds,
                windowFrames: sensitiveWindows.map(\.frame)
            ) ?? cgImage
        } else {
            finalImage = cgImage
        }

        // If user drew a Magic Pointer / Circle-to-Ask lasso box, visually frame it on the sent image so Gemini focuses sharply on it while keeping full-screen context!
        if let region = highlightRegion {
            finalImage = Self.drawSelectionFrame(in: finalImage, normalizedRect: region) ?? finalImage
        }

        guard let jpegData = Self.encodeJPEG(image: finalImage, quality: jpegQuality) else {
            throw ScreenCaptureError.encodingFailed
        }

        let (appContext, targetRunningApp): (ActiveAppContext, NSRunningApplication?) = await MainActor.run {
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let wsFront = NSWorkspace.shared.frontmostApplication
            let resolved: NSRunningApplication?
            if let wsFront, wsFront.processIdentifier != ownPID {
                resolved = wsFront
            } else if let preferredApp, !preferredApp.isTerminated, preferredApp.processIdentifier != ownPID {
                resolved = preferredApp
            } else {
                resolved = wsFront
            }
            return (Self.readFrontmostAppContext(preferredApp: resolved), resolved)
        }

        // Fast bounded Accessibility UI tree walk + cursor hit-test + browser tab URL extraction!
        let axTree = AccessibilityTreeService.captureTree(
            for: targetRunningApp,
            displayBounds: displayBounds,
            cursorPoint: cursorNorm
        )
        let browserURL = BrowserContextService.readActiveBrowserURL(
            for: targetRunningApp,
            redactedBundleIDs: settings.redactedBundleIDs
        )
        captureLogger.info("Accessibility tree captured \(axTree.elements.count) interactive elements")

        let pHash = Self.perceptualHash(of: finalImage)

        return ScreenContextSnapshot(
            jpegData: jpegData,
            displayBounds: displayBounds,
            scaleFactor: scale,
            activeAppName: appContext.appName,
            activeAppBundleID: appContext.bundleID,
            activeWindowTitle: appContext.windowTitle,
            activeBrowserURL: browserURL,
            focusedElementSummary: appContext.focusedSummary,
            selectedText: appContext.selectedText,
            cursorPoint: cursorNorm,
            croppedRegionRect: highlightRegion,
            uiElements: axTree.elements,
            elementUnderCursor: axTree.elementUnderCursor,
            redactedWindowCount: sensitiveWindows.count,
            perceptualHash: pHash
        )
    }

    // MARK: - Live Frame Streaming (~1 FPS for Gemini Live API)

    public func startLiveFrameStream(
        settings: AppSettings,
        onFrame: @escaping @Sendable (ScreenContextSnapshot) -> Void
    ) {
        stopLiveFrameStream()
        let intervalNanos = UInt64(max(0.25, 1.0 / max(0.2, settings.liveFramesPerSecond)) * 1_000_000_000)

        liveTimer = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                if let snapshot = try? await self?.captureSnapshot(settings: settings, maxDimension: 1024, jpegQuality: 0.62) {
                    onFrame(snapshot)
                }
                try? await Task.sleep(nanoseconds: intervalNanos)
            }
        }
    }

    public func stopLiveFrameStream() {
        liveTimer?.cancel()
        liveTimer = nil
    }

    // MARK: - Privacy Redaction

    public static func redactRegions(
        in image: CGImage,
        displayBounds: CGRect,
        windowFrames: [CGRect]
    ) -> CGImage? {
        guard displayBounds.width > 0, displayBounds.height > 0 else { return image }
        let width = image.width
        let height = image.height

        guard let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1.0))

        let scaleX = CGFloat(width) / displayBounds.width
        let scaleY = CGFloat(height) / displayBounds.height

        for frame in windowFrames {
            let localX = (frame.origin.x - displayBounds.origin.x) * scaleX
            let localYTop = (frame.origin.y - displayBounds.origin.y) * scaleY
            let rectW = frame.width * scaleX
            let rectH = frame.height * scaleY
            // CGContext origin is bottom-left; SCWindow frame is top-left display coords
            let cgY = CGFloat(height) - localYTop - rectH
            ctx.fill(CGRect(x: localX, y: cgY, width: rectW, height: rectH))
        }

        return ctx.makeImage()
    }

    public static func drawSelectionFrame(in image: CGImage, normalizedRect: NormalizedRect) -> CGImage? {
        let width = image.width
        let height = image.height
        guard let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let rx = (CGFloat(normalizedRect.x) / 1000.0) * CGFloat(width)
        let ryTop = (CGFloat(normalizedRect.y) / 1000.0) * CGFloat(height)
        let rw = (CGFloat(normalizedRect.width) / 1000.0) * CGFloat(width)
        let rh = (CGFloat(normalizedRect.height) / 1000.0) * CGFloat(height)
        let cgY = CGFloat(height) - ryTop - rh

        ctx.setStrokeColor(CGColor(red: 0.24, green: 0.62, blue: 1.0, alpha: 0.95))
        ctx.setLineWidth(4.0)
        ctx.stroke(CGRect(x: rx, y: cgY, width: rw, height: rh))
        return ctx.makeImage()
    }

    // MARK: - Frontmost App & Accessibility Context

    public struct ActiveAppContext: Sendable {
        public let appName: String
        public let bundleID: String
        public let windowTitle: String
        public let focusedSummary: String
        public let selectedText: String
    }

    public static func readFrontmostAppContext(preferredApp: NSRunningApplication? = nil) -> ActiveAppContext {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let workspaceFront = NSWorkspace.shared.frontmostApplication
        let targetApp: NSRunningApplication?
        if let workspaceFront, workspaceFront.processIdentifier != ownPID {
            targetApp = workspaceFront
        } else if let preferredApp, !preferredApp.isTerminated, preferredApp.processIdentifier != ownPID {
            targetApp = preferredApp
        } else {
            targetApp = workspaceFront
        }

        let appName = targetApp?.localizedName ?? "Desktop"
        let bundleID = targetApp?.bundleIdentifier ?? ""

        guard AXIsProcessTrusted(), let pid = targetApp?.processIdentifier else {
            return ActiveAppContext(appName: appName, bundleID: bundleID, windowTitle: "", focusedSummary: "", selectedText: "")
        }

        let appElement = AXUIElementCreateApplication(pid)
        // Guard against sluggish apps hanging Accessibility IPC
        AXUIElementSetMessagingTimeout(appElement, 0.35)
        var windowTitle = ""
        var focusedSummary = ""
        var selectedText = ""

        var focusedWindowRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowRef) == .success,
           let winRef = focusedWindowRef {
            let winEl = winRef as! AXUIElement
            var titleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(winEl, kAXTitleAttribute as CFString, &titleRef) == .success,
               let title = titleRef as? String {
                windowTitle = title
            }
        }

        var focusedElRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedElRef) == .success,
           let elRef = focusedElRef {
            let el = elRef as! AXUIElement
            var roleRef: CFTypeRef?
            var subroleRef: CFTypeRef?
            var titleRef: CFTypeRef?
            var selectedRef: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
            AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &subroleRef)
            AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &titleRef)
            AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &selectedRef)

            let role = (roleRef as? String) ?? ""
            let subrole = (subroleRef as? String) ?? ""
            let title = (titleRef as? String) ?? ""
            focusedSummary = [role, subrole, title].filter { !$0.isEmpty }.joined(separator: " / ")
            if let sel = selectedRef as? String {
                selectedText = sel.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        return ActiveAppContext(
            appName: appName,
            bundleID: bundleID,
            windowTitle: windowTitle,
            focusedSummary: focusedSummary,
            selectedText: selectedText
        )
    }

    // MARK: - Perceptual Screen Fingerprint (Post-Action Verification)

    /// Computes a fast 64-bit 8×8 grayscale average hash (`aHash`) of a screenshot in <0.2ms
    /// so autonomous multi-step runs can detect when a click or shortcut had no visible effect and adapt.
    public static func perceptualHash(of image: CGImage) -> UInt64 {
        let size = 8
        var pixels = [UInt8](repeating: 0, count: size * size)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.linearGray),
              let ctx = CGContext(
                data: &pixels,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: size,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
              ) else {
            return 0
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        let total = pixels.reduce(0) { $0 + Int($1) }
        let avg = total / pixels.count
        var hash: UInt64 = 0
        for (i, px) in pixels.enumerated() where Int(px) >= avg {
            hash |= (UInt64(1) << UInt64(i))
        }
        return hash
    }

    public static func hammingDistance(_ lhs: UInt64, _ rhs: UInt64) -> Int {
        (lhs ^ rhs).nonzeroBitCount
    }

    // MARK: - JPEG Encoder

    public static func encodeJPEG(image: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
