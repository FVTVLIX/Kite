import AppKit
import SwiftUI

/// Borderless floating panel docked at the MacBook Top Notch that accepts keyboard input
/// and handles `Escape` cleanly to dismiss the bubble or notch HUD immediately.
final class KiteFloatingPanel: NSPanel {
    var onEscapePressed: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }
}

/// Controls the three floating Kite windows for buttery-smooth 120Hz performance:
/// 1) Tiny dedicated `starWindow` (`48×48` at rest, `372×260` when bubble is visible) that moves
///    via hardware-accelerated `setFrameOrigin` with ZERO SwiftUI redraws and ZERO browser lag!
/// 2) On-demand full-screen `overlayWindow` (`annotations`, `edgeAura`, `regionSelect`) that stays
///    completely ordered OUT (0% WindowServer cost) whenever no highlight/lasso/aura is active!
/// 3) Top-Notch docked floating Command Capsule (`hudPanel`) that drops down smoothly and auto-hides.
@MainActor
public final class OverlayWindowController {
    private var starWindow: NSWindow?
    private let starLayout = StarWindowLayout()
    private var currentStarExpanded: Bool = false
    private var lastStarCenter: NSPoint = NSEvent.mouseLocation

    private var overlayWindow: NSWindow?
    private var hudPanel: KiteFloatingPanel?
    private let coordinator: KiteCoordinator
    private let onOpenSettings: () -> Void

    public init(coordinator: KiteCoordinator, onOpenSettings: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onOpenSettings = onOpenSettings

        coordinator.hudScreenRectProvider = { [weak self] in
            guard let panel = self?.hudPanel, panel.isVisible else { return nil }
            var frame = panel.frame
            // The notch capsule lives at the TOP of the 360pt panel; keep lower transparent space click-through
            if self?.coordinator.chatMessages.isEmpty == true
                && self?.coordinator.lastAssistantMessage.isEmpty == true
                && self?.coordinator.pendingConfirmation == nil
                && self?.coordinator.isAutomationRunning == false
                && self?.coordinator.isGuidedTourActive == false
                && self?.coordinator.activeWalkthroughSteps.isEmpty == true {
                let topHeight: CGFloat = 86
                frame.origin.y = frame.maxY - topHeight
                frame.size.height = topHeight
            }
            return frame
        }

        coordinator.onStarScreenPointChanged = { [weak self] center in
            self?.moveStarWindow(toStarCenter: center)
        }
    }

    /// Kept for API compatibility; corner launcher button is removed so only the cursor Star & Top Notch HUD appear.
    public func setLauncherVisible(_ visible: Bool) {
        // Intentionally no bottom-right corner icon.
    }

    public func setStarVisible(_ visible: Bool) {
        if visible && !coordinator.isSelectingRegion {
            ensureStarWindow()
            syncStarWindowSizeAndPosition(starCenter: coordinator.currentStarScreenPoint())
            starWindow?.orderFrontRegardless()
        } else {
            starWindow?.orderOut(nil)
        }
    }

    public func syncDynamicWindows() {
        // 1. Sync compact vs expanded starWindow (only resizes when bubble visibility changes)
        if coordinator.isStarVisible && !coordinator.isSelectingRegion {
            ensureStarWindow()
            let currentCenter = coordinator.isAutopilotActive ? lastStarCenter : coordinator.currentStarScreenPoint()
            lastStarCenter = currentCenter
            syncStarWindowSizeAndPosition(starCenter: currentCenter)
            if starWindow?.isVisible != true {
                starWindow?.orderFrontRegardless()
            }
        } else {
            starWindow?.orderOut(nil)
        }

        // 2. Keep full-screen overlayWindow ordered OUT whenever idle so browsers never pay full-screen compositing!
        let needsFullOverlay = !coordinator.annotations.isEmpty
            || coordinator.isSelectingRegion
            || coordinator.shouldShowEdgeAura

        if needsFullOverlay {
            let screen = targetScreen()
            ensureOverlayWindow(on: screen)
            if overlayWindow?.frame != screen.frame {
                overlayWindow?.setFrame(screen.frame, display: false)
            }
            overlayWindow?.ignoresMouseEvents = !coordinator.isSelectingRegion
            if overlayWindow?.isVisible != true {
                overlayWindow?.orderFrontRegardless()
            }
        } else {
            overlayWindow?.ignoresMouseEvents = true
            overlayWindow?.orderOut(nil)
        }
    }

    public func show() {
        let screen = targetScreen()
        ensureHUDPanel(on: screen)
        syncDynamicWindows()

        positionNotchHUD(on: screen, animated: true)
        NSApp.activate(ignoringOtherApps: true)
        hudPanel?.makeKeyAndOrderFront(nil)
    }

    /// Hides only the Top Notch HUD bar, keeping the tiny cursor Kite Star visible whenever `isStarVisible` is true!
    public func hide() {
        hudPanel?.orderOut(nil)
        syncDynamicWindows()
    }

    public func setRegionSelectActive(_ active: Bool) {
        let screen = targetScreen()
        ensureOverlayWindow(on: screen)
        overlayWindow?.setFrame(screen.frame, display: true)
        overlayWindow?.ignoresMouseEvents = !active

        if active {
            starWindow?.orderOut(nil)
            hudPanel?.orderOut(nil)
            overlayWindow?.level = .screenSaver
            NSApp.activate(ignoringOtherApps: true)
            overlayWindow?.makeKeyAndOrderFront(nil)
            NSCursor.crosshair.push()
        } else {
            NSCursor.pop()
            syncDynamicWindows()
            if coordinator.isSummoned {
                positionNotchHUD(on: screen, animated: false)
                hudPanel?.makeKeyAndOrderFront(nil)
            }
        }
    }

    // MARK: - Zero-Redraw Hardware Star Positioning

    private func moveStarWindow(toStarCenter center: NSPoint) {
        lastStarCenter = center
        guard coordinator.isStarVisible, !coordinator.isSelectingRegion else { return }
        ensureStarWindow()
        syncStarWindowSizeAndPosition(starCenter: center)
    }

    private func syncStarWindowSizeAndPosition(starCenter center: NSPoint) {
        guard let win = starWindow else { return }
        let expanded = coordinator.shouldShowCursorBubble
        let screen = screenContaining(center)

        if expanded {
            let size = KiteCursorStarView.expandedSize
            let inset = KiteCursorStarView.starCenterInset
            let flipLeft = center.x > (screen.frame.maxX - 300)

            if starLayout.placeBubbleOnLeft != flipLeft {
                starLayout.placeBubbleOnLeft = flipLeft
            }

            let starLocalX = flipLeft ? (size.width - inset) : inset
            let starLocalY = size.height - inset // top-anchored inside AppKit bottom-left coordinates

            var originX = round(center.x - starLocalX)
            var originY = round(center.y - starLocalY)

            // Keep expanded bubble readable inside screen bounds
            originX = min(max(originX, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
            originY = min(max(originY, screen.frame.minY + 12), screen.frame.maxY - size.height - 8)

            if !currentStarExpanded || win.frame.size != size {
                currentStarExpanded = true
                win.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: size), display: true)
            } else {
                win.setFrameOrigin(NSPoint(x: originX, y: originY))
            }
        } else {
            let size = KiteCursorStarView.compactSize
            let inset = KiteCursorStarView.starCenterInset
            let origin = NSPoint(x: round(center.x - inset), y: round(center.y - inset))

            if currentStarExpanded || win.frame.size != size {
                currentStarExpanded = false
                win.setFrame(NSRect(origin: origin, size: size), display: true)
            } else {
                // Pure GPU WindowServer origin move — zero SwiftUI diffing, zero redraws!
                win.setFrameOrigin(origin)
            }
        }
    }

    private func screenContaining(_ point: NSPoint) -> NSScreen {
        NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    private func targetScreen() -> NSScreen {
        screenContaining(NSEvent.mouseLocation)
    }

    private func ensureStarWindow() {
        guard starWindow == nil else { return }
        let initialSize = KiteCursorStarView.compactSize
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.backgroundColor = .clear
        win.isOpaque = false
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.level = .screenSaver
        win.minSize = KiteCursorStarView.compactSize
        win.maxSize = NSSize(width: 440, height: 340)
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let hosting = NSHostingView(rootView: KiteCursorStarView(coordinator: coordinator, layout: starLayout))
        // Critical: prevent NSHostingView from locking NSWindow.maxSize to 48x48 when compact!
        hosting.sizingOptions = []
        win.contentView = hosting
        self.starWindow = win
    }

    private func ensureOverlayWindow(on screen: NSScreen) {
        guard overlayWindow == nil else { return }
        let win = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.backgroundColor = .clear
        win.isOpaque = false
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.level = .screenSaver
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let hosting = NSHostingView(rootView: KiteOverlayView(coordinator: coordinator))
        hosting.sizingOptions = []
        // Critical: disable macOS safe-area insets (notch / menu bar) so (0,0) aligns pixel-for-pixel with ScreenCaptureKit!
        hosting.safeAreaRegions = []
        win.contentView = hosting
        self.overlayWindow = win
    }

    private func ensureHUDPanel(on screen: NSScreen) {
        guard hudPanel == nil else { return }
        let panel = KiteFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onEscapePressed = { [weak self] in
            guard let self else { return }
            if !self.coordinator.cursorBubbleText.isEmpty || !self.coordinator.annotations.isEmpty {
                self.coordinator.dismissBubbleAndHighlights()
            } else {
                self.coordinator.dismiss()
            }
        }

        let hosting = NSHostingView(
            rootView: KiteHUDView(coordinator: coordinator, onOpenSettings: onOpenSettings)
        )
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = hosting
        self.hudPanel = panel
        positionNotchHUD(on: screen, animated: false)
    }

    /// Exposed for unit testing window expansion without clipping.
    public var debugStarWindowFrame: CGRect? {
        starWindow?.frame
    }

    /// Positions the floating capsule centered under the MacBook notch on notched displays,
    /// or cleanly below the menu bar on external flat monitors.
    private func positionNotchHUD(on screen: NSScreen, animated: Bool) {
        guard let panel = hudPanel else { return }
        let full = screen.frame
        let visible = screen.visibleFrame
        let width: CGFloat = 520
        let height: CGFloat = 520

        let x = full.midX - width / 2
        // Detect physical MacBook notch (auxiliary top-left & top-right safe areas exist around the notch)
        let hasPhysicalNotch = screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil
        // Slight clean floating pop-out margin beneath the notch/menu bar
        let topGap: CGFloat = hasPhysicalNotch ? 8 : 14
        let topEdge = visible.maxY - topGap
        let finalFrame = NSRect(x: x, y: topEdge - height, width: width, height: height)

        if animated {
            let startFrame = NSRect(x: x, y: topEdge - height + 18, width: width, height: height)
            panel.alphaValue = 0
            panel.setFrame(startFrame, display: true)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.26
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(finalFrame, display: true)
            }
        } else {
            panel.alphaValue = 1
            panel.setFrame(finalFrame, display: true)
        }
    }
}
