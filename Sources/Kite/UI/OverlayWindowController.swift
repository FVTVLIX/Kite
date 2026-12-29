import AppKit
import SwiftUI

/// Borderless floating panel docked at the MacBook Top Notch that accepts keyboard input,
/// promotes passive hover-peek to active focus on the very first mouse click,
/// and handles `Escape` cleanly to dismiss the bubble or retract back into the notch.
final class KiteFloatingPanel: NSPanel {
    var onEscapePressed: (() -> Void)?
    var onFirstMouseClick: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            onFirstMouseClick?()
            if !isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                makeKeyAndOrderFront(nil)
            }
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }
}

/// Hosting view that accepts first-mouse clicks even while the notch panel is passively peeking.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

/// Shares exact physical MacBook notch vs. flat external monitor metrics with `KiteHUDView`.
@MainActor
public final class NotchWindowMetrics: ObservableObject {
    @Published public var hasPhysicalNotch: Bool = false
    @Published public var notchHeight: CGFloat = 0

    public init() {}
}

/// Controls the three floating Kite windows for buttery-smooth 120Hz performance:
/// 1) Tiny dedicated `starWindow` (`48×48` at rest, `304×196` when bubble is visible) that moves
///    via hardware-accelerated `setFrameOrigin` with ZERO SwiftUI redraws and ZERO browser lag!
/// 2) On-demand full-screen `overlayWindow` (`annotations`, `edgeAura`, `regionSelect`) that stays
///    completely ordered OUT (0% WindowServer cost) whenever no highlight/lasso/aura is active!
/// 3) Dynamic Island / HeyClicky Top-Notch Panel (`hudPanel`) that peeks out on notch hover,
///    blooms smoothly into the adaptive iOS-style chat window, and retracts back into the notch.
@MainActor
public final class OverlayWindowController {
    private var starWindow: NSWindow?
    private let starLayout = StarWindowLayout()
    private var currentStarExpanded: Bool = false
    private var lastStarCenter: NSPoint = NSEvent.mouseLocation

    private var overlayWindow: NSWindow?
    private var hudPanel: KiteFloatingPanel?
    private let notchMetrics = NotchWindowMetrics()
    private var currentNotchPresentation: NotchPresentation = .hidden
    private let coordinator: KiteCoordinator
    private let onOpenSettings: () -> Void

    public init(coordinator: KiteCoordinator, onOpenSettings: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onOpenSettings = onOpenSettings

        coordinator.hudScreenRectProvider = { [weak self] in
            guard let self, let panel = self.hudPanel, panel.isVisible else { return nil }
            let hasControls = self.coordinator.pendingConfirmation != nil
                || self.coordinator.isAutomationRunning
                || self.coordinator.isGuidedTourActive
                || !self.coordinator.activeWalkthroughSteps.isEmpty
            let chatHeight = KiteHUDView.adaptiveChatHeight(
                messages: self.coordinator.chatMessages,
                hasInlineControlCards: hasControls
            )
            let visibleHeight = min(panel.frame.size.height, self.notchMetrics.notchHeight + chatHeight + 16)
            let cardWidth = min(panel.frame.size.width, 480)
            return CGRect(
                x: panel.frame.midX - cardWidth / 2,
                y: panel.frame.maxY - visibleHeight,
                width: cardWidth,
                height: visibleHeight
            )
        }

        coordinator.onStarScreenPointChanged = { [weak self] center in
            self?.moveStarWindow(toStarCenter: center)
        }
    }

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

    // MARK: - 3-State Dynamic Notch Presentation (.hidden / .peeking / .expanded)

    public func setNotchPresentation(_ presentation: NotchPresentation) {
        let previous = currentNotchPresentation
        currentNotchPresentation = presentation

        switch presentation {
        case .hidden:
            retractNotchPanel()
            syncDynamicWindows()

        case .peeking:
            let screen = targetScreen()
            ensureHUDPanel(on: screen)
            updateNotchMetrics(for: screen)
            syncDynamicWindows()
            positionNotchPanel(for: .peeking, on: screen, fromPrevious: previous)
            // Peek WITHOUT stealing keyboard focus from the user's active app!
            hudPanel?.orderFrontRegardless()

        case .expanded:
            let screen = targetScreen()
            ensureHUDPanel(on: screen)
            updateNotchMetrics(for: screen)
            syncDynamicWindows()
            positionNotchPanel(for: .expanded, on: screen, fromPrevious: previous)
            NSApp.activate(ignoringOtherApps: true)
            hudPanel?.makeKeyAndOrderFront(nil)
        }
    }

    public func show() {
        setNotchPresentation(.expanded)
    }

    public func hide() {
        setNotchPresentation(.hidden)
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
            if coordinator.notchPresentation == .expanded {
                setNotchPresentation(.expanded)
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
            let starLocalY = size.height - inset

            var originX = round(center.x - starLocalX)
            var originY = round(center.y - starLocalY)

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

    private func updateNotchMetrics(for screen: NSScreen) {
        let hasNotch = screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil
        let height = hasNotch ? max(30, screen.frame.maxY - screen.visibleFrame.maxY) : 0
        if notchMetrics.hasPhysicalNotch != hasNotch {
            notchMetrics.hasPhysicalNotch = hasNotch
        }
        if abs(notchMetrics.notchHeight - height) > 0.5 {
            notchMetrics.notchHeight = height
        }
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
        hosting.safeAreaRegions = []
        win.contentView = hosting
        self.overlayWindow = win
    }

    private func ensureHUDPanel(on screen: NSScreen) {
        guard hudPanel == nil else { return }
        let panel = KiteFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 540),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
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
        panel.onFirstMouseClick = { [weak self] in
            self?.coordinator.engageNotchChatFromPeek()
        }

        let hosting = FirstMouseHostingView(
            rootView: KiteHUDView(
                coordinator: coordinator,
                notchMetrics: notchMetrics,
                onOpenSettings: onOpenSettings
            )
        )
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.hudPanel = panel
    }

    private func positionNotchPanel(
        for state: NotchPresentation,
        on screen: NSScreen,
        fromPrevious previous: NotchPresentation
    ) {
        guard let panel = hudPanel else { return }
        let full = screen.frame
        let visible = screen.visibleFrame
        let hasNotch = notchMetrics.hasPhysicalNotch
        let notchH = notchMetrics.notchHeight

        // On notched MacBooks, draw flush with screen.frame.maxY above the menu bar so Kite merges organically with the hardware notch!
        panel.level = hasNotch
            ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
            : .statusBar

        let topAnchorY: CGFloat = hasNotch ? full.maxY : (visible.maxY - 6)
        // Always use one consistent unified chat window size (never jumps or flips between two sizes!)
        let targetWidth: CGFloat = 504
        let targetHeight: CGFloat = notchH + 516
        let targetX = round(full.midX - targetWidth / 2)
        let finalFrame = NSRect(x: targetX, y: topAnchorY - targetHeight, width: targetWidth, height: targetHeight)

        if previous == .hidden {
            // Slide smoothly straight down out of the notch edge
            let startFrame = NSRect(x: targetX, y: finalFrame.origin.y + 26, width: targetWidth, height: targetHeight)
            if !panel.isVisible || panel.alphaValue < 0.05 {
                panel.alphaValue = 0
                panel.setFrame(startFrame, display: true)
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.26
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(finalFrame, display: true)
            }
        } else {
            // Already visible (.peeking -> .expanded): keep rock-steady in place with zero jump!
            if panel.frame != finalFrame || panel.alphaValue < 1 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.16
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    panel.animator().alphaValue = 1
                    panel.animator().setFrame(finalFrame, display: true)
                }
            }
        }
    }

    private func retractNotchPanel() {
        guard let panel = hudPanel, panel.isVisible else { return }
        var retracted = panel.frame
        retracted.origin.y += 24
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(retracted, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.currentNotchPresentation == .hidden else { return }
                self.hudPanel?.orderOut(nil)
                self.hudPanel?.alphaValue = 1
            }
        })
    }

    /// Exposed for unit testing window geometry & state transitions.
    public var debugStarWindowFrame: CGRect? {
        starWindow?.frame
    }

    public var debugHUDPanelFrame: CGRect? {
        hudPanel?.frame
    }

    public var debugHUDContentViewSize: CGSize? {
        hudPanel?.contentView?.frame.size
    }
}
