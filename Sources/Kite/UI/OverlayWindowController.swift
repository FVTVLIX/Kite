import AppKit
import QuartzCore
import SwiftUI

/// Borderless floating panel docked at the MacBook Top Notch that accepts keyboard input,
/// promotes passive hover-peek to active focus on the very first mouse click,
/// supports trackpad swipe-up-to-tuck, and handles `Escape` cleanly.
final class KiteFloatingPanel: NSPanel {
    var onEscapePressed: (() -> Void)?
    var onFirstMouseClick: (() -> Void)?
    var onSwipeUpToDismiss: (() -> Void)?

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
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

/// Shares exact physical MacBook notch geometry (height + camera cutout width) & spring state with `KiteHUDView`.
@MainActor
public final class NotchWindowMetrics: ObservableObject {
    @Published public var hasPhysicalNotch: Bool = false
    @Published public var notchHeight: CGFloat = 0
    @Published public var notchCutoutWidth: CGFloat = 216
    /// Drives the bouncy Dynamic Island SwiftUI spring bloom/tuck animation inside `KiteHUDView`.
    @Published public var isPresented: Bool = false
    /// Drives the compact idle notch wings expand/retract animation inside `NotchLiveActivityView`.
    @Published public var isLiveActivityVisible: Bool = false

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
    private var liveActivityPanel: NSPanel?
    private let notchMetrics = NotchWindowMetrics()
    private var currentNotchPresentation: NotchPresentation = .hidden
    private var hideOrderOutTask: Task<Void, Never>?
    private var presentAnimationTask: Task<Void, Never>?
    private var liveActivityHideTask: Task<Void, Never>?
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
            let sizePreset = self.coordinator.settings.notchSize
            let chatHeight = KiteHUDView.adaptiveChatHeight(
                messages: self.coordinator.chatMessages,
                hasInlineControlCards: hasControls,
                sizePreset: sizePreset,
                selectedTab: self.coordinator.selectedNotchTab,
                hasAttachments: !self.coordinator.pendingAttachments.isEmpty
            )
            let wingH: CGFloat = self.notchMetrics.hasPhysicalNotch ? max(36, self.notchMetrics.notchHeight) : 40
            let visibleHeight = min(panel.frame.size.height, wingH + chatHeight + 12)
            let cardWidth = min(panel.frame.size.width, sizePreset.cardWidth + 32)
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

        prewarmHUDPanel()
    }

    /// Pre-creates and lays out `hudPanel` offscreen at launch with exact screen notch metrics
    /// so the very first hover-peek never flashes an un-laid-out or wrong-geometry frame.
    public func prewarmHUDPanel() {
        guard !NSScreen.screens.isEmpty else { return }
        let screen = targetScreen()
        updateNotchMetrics(for: screen)
        ensureHUDPanel(on: screen)
        guard let panel = hudPanel else { return }
        notchMetrics.isPresented = false
        panel.alphaValue = 0
        panel.setFrame(computedHUDFrame(on: screen), display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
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

        // 3. Compact idle notch live activity wings (hidden immediately when main HUD or region select is active)
        syncLiveActivityWindow()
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
            updateNotchMetrics(for: screen)
            ensureHUDPanel(on: screen)
            syncDynamicWindows()
            positionNotchPanel(for: .peeking, on: screen, fromPrevious: previous)
            // Bring Kite to the front & focus the composer immediately on hover so user can type right away!
            NSApp.activate(ignoringOtherApps: true)
            hudPanel?.makeKeyAndOrderFront(nil)

        case .expanded:
            let screen = targetScreen()
            updateNotchMetrics(for: screen)
            ensureHUDPanel(on: screen)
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
            syncLiveActivityWindow()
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
        let auxLeft = screen.auxiliaryTopLeftArea
        let auxRight = screen.auxiliaryTopRightArea
        let hasNotch = auxLeft != nil && auxRight != nil
        let height = hasNotch ? max(30, screen.frame.maxY - screen.visibleFrame.maxY) : 0
        let cutoutWidth: CGFloat = {
            if let l = auxLeft, let r = auxRight {
                return min(max(r.minX - l.maxX, 170), 260)
            }
            return 216
        }()
        if notchMetrics.hasPhysicalNotch != hasNotch {
            notchMetrics.hasPhysicalNotch = hasNotch
        }
        if abs(notchMetrics.notchHeight - height) > 0.5 {
            notchMetrics.notchHeight = height
        }
        if abs(notchMetrics.notchCutoutWidth - cutoutWidth) > 0.5 {
            notchMetrics.notchCutoutWidth = cutoutWidth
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
        win.animationBehavior = .none
        win.isRestorable = false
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
        win.animationBehavior = .none
        win.isRestorable = false
        win.level = .screenSaver
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let hosting = NSHostingView(rootView: KiteOverlayView(coordinator: coordinator))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        win.contentView = hosting
        self.overlayWindow = win
    }

    private func computedHUDFrame(on screen: NSScreen) -> NSRect {
        let full = screen.frame
        let visible = screen.visibleFrame
        let hasNotch = notchMetrics.hasPhysicalNotch
        let notchH = notchMetrics.notchHeight
        let topAnchorY: CGFloat = hasNotch ? full.maxY : (visible.maxY - 6)
        let targetWidth: CGFloat = coordinator.settings.notchSize.panelWidth
        let targetHeight: CGFloat = notchH + 660
        let targetX = round(full.midX - targetWidth / 2)
        return NSRect(x: targetX, y: topAnchorY - targetHeight, width: targetWidth, height: targetHeight)
    }

    private func ensureHUDPanel(on screen: NSScreen) {
        guard hudPanel == nil else { return }
        let initialFrame = computedHUDFrame(on: screen)
        let panel = KiteFloatingPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.alphaValue = 0
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.isRestorable = false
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
        panel.contentView?.layoutSubtreeIfNeeded()
        self.hudPanel = panel
    }

    private func positionNotchPanel(
        for state: NotchPresentation,
        on screen: NSScreen,
        fromPrevious previous: NotchPresentation
    ) {
        guard let panel = hudPanel else { return }
        hideOrderOutTask?.cancel()
        hideOrderOutTask = nil
        presentAnimationTask?.cancel()
        presentAnimationTask = nil

        let hasNotch = notchMetrics.hasPhysicalNotch

        // On notched MacBooks, draw flush with screen.frame.maxY above the menu bar so Kite merges organically with the hardware notch!
        panel.level = hasNotch
            ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
            : .statusBar

        let finalFrame = computedHUDFrame(on: screen)

        if previous == .hidden {
            if !panel.isVisible {
                // Keep window invisible while SwiftUI commits the tucked layout at exact notch coordinates
                // and WindowServer / NSGlassEffectView allocates backing surfaces; then reveal atomically.
                notchMetrics.isPresented = false
                panel.alphaValue = 0
                if panel.frame != finalFrame {
                    panel.setFrame(finalFrame, display: false)
                }
                panel.contentView?.layoutSubtreeIfNeeded()
                CATransaction.flush()
                presentAnimationTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 34_000_000)
                    guard !Task.isCancelled, let self, self.currentNotchPresentation != .hidden else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.hudPanel?.alphaValue = 1
                    CATransaction.commit()
                    self.notchMetrics.isPresented = true
                }
            } else {
                // User re-entered notch mid-retract: immediately bounce right back open!
                if panel.frame != finalFrame {
                    panel.setFrame(finalFrame, display: false)
                }
                panel.alphaValue = 1
                notchMetrics.isPresented = true
            }
        } else {
            // Already open (.peeking -> .expanded or resize): stay rock-steady with zero re-bounce!
            if panel.frame != finalFrame {
                panel.setFrame(finalFrame, display: true)
            }
            panel.alphaValue = 1
            notchMetrics.isPresented = true
        }
    }

    private func retractNotchPanel() {
        presentAnimationTask?.cancel()
        presentAnimationTask = nil
        hideOrderOutTask?.cancel()
        hideOrderOutTask = nil

        guard hudPanel?.isVisible == true else {
            notchMetrics.isPresented = false
            hudPanel?.alphaValue = 0
            return
        }

        // Trigger the snappy spring tuck-back directly into the MacBook notch, then hide invisibly once settled
        notchMetrics.isPresented = false
        hideOrderOutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 340_000_000)
            guard !Task.isCancelled, let self, self.currentNotchPresentation == .hidden else { return }
            self.hudPanel?.alphaValue = 0
            self.hudPanel?.orderOut(nil)
        }
    }

    private func ensureLiveActivityPanel(on screen: NSScreen) {
        guard liveActivityPanel == nil else { return }
        let frame = computedLiveActivityFrame(on: screen)
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.alphaValue = 0
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let hosting = FirstMouseHostingView(
            rootView: NotchLiveActivityView(
                coordinator: coordinator,
                notchMetrics: notchMetrics
            )
        )
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.contentView?.layoutSubtreeIfNeeded()
        self.liveActivityPanel = panel
    }

    private func computedLiveActivityFrame(on screen: NSScreen) -> NSRect {
        if notchMetrics.hasPhysicalNotch {
            let width = notchMetrics.notchCutoutWidth + 116 + 20
            let height = max(32, notchMetrics.notchHeight)
            return NSRect(
                x: round(screen.frame.midX - width / 2),
                y: screen.frame.maxY - height,
                width: width,
                height: height
            )
        } else {
            let width: CGFloat = 228
            let height: CGFloat = 30
            return NSRect(
                x: round(screen.frame.midX - width / 2),
                y: screen.visibleFrame.maxY - height - 4,
                width: width,
                height: height
            )
        }
    }

    private func syncLiveActivityWindow() {
        let shouldShow = coordinator.activeNotchLiveActivity != nil
            && currentNotchPresentation == .hidden
            && !coordinator.isSelectingRegion

        guard !NSScreen.screens.isEmpty else {
            notchMetrics.isLiveActivityVisible = shouldShow
            return
        }

        if shouldShow {
            liveActivityHideTask?.cancel()
            liveActivityHideTask = nil
            let screen = targetScreen()
            updateNotchMetrics(for: screen)
            ensureLiveActivityPanel(on: screen)
            guard let panel = liveActivityPanel else { return }
            panel.level = notchMetrics.hasPhysicalNotch
                ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
                : .statusBar
            let targetFrame = computedLiveActivityFrame(on: screen)
            if panel.frame != targetFrame {
                panel.setFrame(targetFrame, display: false)
            }
            panel.alphaValue = 1
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
            notchMetrics.isLiveActivityVisible = true
        } else {
            notchMetrics.isLiveActivityVisible = false
            if currentNotchPresentation != .hidden || coordinator.isSelectingRegion {
                liveActivityHideTask?.cancel()
                liveActivityHideTask = nil
                liveActivityPanel?.alphaValue = 0
                liveActivityPanel?.orderOut(nil)
            } else if liveActivityPanel?.isVisible == true {
                liveActivityHideTask?.cancel()
                liveActivityHideTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    guard !Task.isCancelled, let self else { return }
                    let stillInactive = self.coordinator.activeNotchLiveActivity == nil
                        || self.currentNotchPresentation != .hidden
                        || self.coordinator.isSelectingRegion
                    if stillInactive {
                        self.liveActivityPanel?.alphaValue = 0
                        self.liveActivityPanel?.orderOut(nil)
                    }
                }
            }
        }
    }

    public func repositionHUDForSettingsChange() {
        guard currentNotchPresentation != .hidden, hudPanel != nil else { return }
        let screen = targetScreen()
        updateNotchMetrics(for: screen)
        positionNotchPanel(for: currentNotchPresentation, on: screen, fromPrevious: currentNotchPresentation)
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

    public var debugHUDPanelAlpha: CGFloat? {
        hudPanel?.alphaValue
    }

    public var debugHUDAnimationBehavior: NSWindow.AnimationBehavior? {
        hudPanel?.animationBehavior
    }

    public var debugHUDIsRestorable: Bool? {
        hudPanel?.isRestorable
    }

    public var debugLiveActivityVisible: Bool {
        notchMetrics.isLiveActivityVisible
    }
}
