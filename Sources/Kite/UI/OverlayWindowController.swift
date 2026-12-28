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

/// Controls the two floating Kite windows:
/// 1) Full-screen transparent overlay (`KiteOverlayView`) for the cursor-attached Gemini Star, auto-hiding speech bubble, single focus highlight & region lasso
/// 2) Top-Notch docked floating glassmorphic Command Capsule (`KiteHUDView`) that drops down cleanly from the notch and auto-hides when idle
@MainActor
public final class OverlayWindowController {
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
            if self?.coordinator.lastAssistantMessage.isEmpty == true && self?.coordinator.pendingConfirmation == nil {
                let topHeight: CGFloat = 86
                frame.origin.y = frame.maxY - topHeight
                frame.size.height = topHeight
            }
            return frame
        }
    }

    /// Kept for API compatibility; corner launcher button is removed so only the cursor Star & Top Notch HUD appear.
    public func setLauncherVisible(_ visible: Bool) {
        // Intentionally no bottom-right corner icon.
    }

    public func setStarVisible(_ visible: Bool) {
        if visible {
            let screen = targetScreen()
            ensureOverlayWindow(on: screen)
            overlayWindow?.setFrame(screen.frame, display: true)
            overlayWindow?.ignoresMouseEvents = !coordinator.isSelectingRegion
            overlayWindow?.orderFrontRegardless()
        } else if !coordinator.isSummoned {
            overlayWindow?.orderOut(nil)
        }
    }

    public func show() {
        let screen = targetScreen()
        ensureOverlayWindow(on: screen)
        ensureHUDPanel(on: screen)

        overlayWindow?.setFrame(screen.frame, display: true)
        overlayWindow?.ignoresMouseEvents = !coordinator.isSelectingRegion
        overlayWindow?.orderFrontRegardless()

        positionNotchHUD(on: screen, animated: true)
        NSApp.activate(ignoringOtherApps: true)
        hudPanel?.makeKeyAndOrderFront(nil)
    }

    /// Hides only the Top Notch HUD bar, keeping the cursor Gemini Star overlay visible whenever `isStarVisible` is true!
    public func hide() {
        overlayWindow?.ignoresMouseEvents = true
        hudPanel?.orderOut(nil)
        if !coordinator.isStarVisible {
            overlayWindow?.orderOut(nil)
        }
    }

    public func setRegionSelectActive(_ active: Bool) {
        let screen = targetScreen()
        ensureOverlayWindow(on: screen)
        overlayWindow?.setFrame(screen.frame, display: true)
        overlayWindow?.ignoresMouseEvents = !active

        if active {
            hudPanel?.orderOut(nil)
            overlayWindow?.level = .screenSaver
            NSApp.activate(ignoringOtherApps: true)
            overlayWindow?.makeKeyAndOrderFront(nil)
            NSCursor.crosshair.push()
        } else {
            NSCursor.pop()
            if coordinator.isSummoned {
                overlayWindow?.orderFrontRegardless()
                positionNotchHUD(on: screen, animated: false)
                hudPanel?.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func targetScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]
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
        win.contentView = NSHostingView(rootView: KiteOverlayView(coordinator: coordinator))
        self.overlayWindow = win
    }

    private func ensureHUDPanel(on screen: NSScreen) {
        guard hudPanel == nil else { return }
        let panel = KiteFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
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
        hosting.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = hosting
        self.hudPanel = panel
        positionNotchHUD(on: screen, animated: false)
    }

    /// Positions the floating capsule centered right under/integrated with the MacBook top notch.
    private func positionNotchHUD(on screen: NSScreen, animated: Bool) {
        guard let panel = hudPanel else { return }
        let full = screen.frame
        let visible = screen.visibleFrame
        let width: CGFloat = 520
        let height: CGFloat = 360

        let x = full.midX - width / 2
        // Sit snugly right below the MacBook notch / menu bar top edge (with a clean 6pt breathing gap)
        let topEdge = visible.maxY - 6
        let finalFrame = NSRect(x: x, y: topEdge - height, width: width, height: height)

        if animated {
            let startFrame = NSRect(x: x, y: topEdge - height + 24, width: width, height: height)
            panel.alphaValue = 0
            panel.setFrame(startFrame, display: true)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(finalFrame, display: true)
            }
        } else {
            panel.alphaValue = 1
            panel.setFrame(finalFrame, display: true)
        }
    }
}
