import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Authentic Native macOS Liquid Glass Notch Companion:
/// - Hardware-merged concave-ear `NotchIslandShape` backed by true macOS 26 `.glassEffect`.
/// - Restrained Apple SF Pro typography, quiet borderless hover-reactive macOS toolbar controls,
///   and Control Center-grade grouped rows in the Style tab (zero SaaS/AI-template clutter).
/// - Flicker-free hardware-coordinate hover detection (no `.blur()` or `.onHover` animation races)
///   and instant auto-hide when the cursor leaves the notch (default, configurable on the Style tab).
public struct KiteHUDView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    @ObservedObject public var notchMetrics: NotchWindowMetrics
    public var onOpenSettings: () -> Void

    @State private var showActivityDrawer = false
    @State private var showThreadsDrawer = false
    @State private var threadSearchQuery = ""
    @State private var slashSelectionIndex = 0
    @State private var isDropTargeted = false
    @FocusState private var isPromptFocused: Bool
    @Namespace private var tabSelectionNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        coordinator: KiteCoordinator,
        notchMetrics: NotchWindowMetrics,
        onOpenSettings: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.notchMetrics = notchMetrics
        self.onOpenSettings = onOpenSettings
    }

    /// Adaptive island height across `Chat`, `Tray`, `Media`, and `Style` tabs.
    public static func adaptiveChatHeight(
        messages: [KiteChatMessage],
        hasInlineControlCards: Bool,
        sizePreset: NotchSizePreset = .standard,
        showCustomizeDrawer: Bool = false,
        selectedTab: NotchTab = .chat,
        hasAttachments: Bool = false
    ) -> CGFloat {
        switch selectedTab {
        case .tray:
            return 316
        case .media:
            return 356
        case .studio:
            return 372
        case .chat:
            let extraControls: CGFloat = (hasInlineControlCards ? 52 : 0) + (hasAttachments ? 32 : 0)
            if messages.isEmpty {
                return min(sizePreset.maxChatHeight, 250 + extraControls)
            }
            let msgCount = messages.count
            let slideCount = messages.reduce(0) { $0 + $1.tourStops.count + $1.walkthroughSteps.count }
            let textChars = messages.reduce(0) { $0 + $1.text.count }
            let hasCodeBlocks = messages.contains { $0.text.contains("```") }
            let estimated = CGFloat(198 + msgCount * 46 + slideCount * 50 + min(140, textChars / 9) + (hasCodeBlocks ? 44 : 0))
            return min(sizePreset.maxChatHeight, max(288, estimated + extraControls))
        }
    }

    private var adaptiveBodyHeight: CGFloat {
        Self.adaptiveChatHeight(
            messages: coordinator.chatMessages,
            hasInlineControlCards: hasInlineControlCards,
            sizePreset: coordinator.settings.notchSize,
            selectedTab: coordinator.selectedNotchTab,
            hasAttachments: !coordinator.pendingAttachments.isEmpty
        )
    }

    private var earRadius: CGFloat {
        notchMetrics.hasPhysicalNotch ? 16 : 0
    }

    private var cardWidth: CGFloat {
        coordinator.settings.notchSize.cardWidth
    }

    private var totalIslandWidth: CGFloat {
        cardWidth + earRadius * 2
    }

    private var isShown: Bool {
        notchMetrics.isPresented
    }

    public static func closedShellSize(
        hasPhysicalNotch: Bool,
        notchCutoutWidth: CGFloat,
        notchHeight: CGFloat
    ) -> CGSize {
        if hasPhysicalNotch {
            return CGSize(width: notchCutoutWidth + 16, height: max(32, notchHeight))
        } else {
            return CGSize(width: 176, height: 28)
        }
    }

    private var islandAnimation: Animation {
        if reduceMotion {
            return .easeOut(duration: 0.14)
        }
        if !isShown {
            return .spring(response: 0.24, dampingFraction: 0.88, blendDuration: 0.04)
        }
        switch coordinator.settings.notchAnimationStyle {
        case .bouncy:
            return .spring(response: 0.36, dampingFraction: 0.72, blendDuration: 0.05)
        case .smooth:
            return .spring(response: 0.34, dampingFraction: 0.88, blendDuration: 0.05)
        case .snappy:
            return .spring(response: 0.24, dampingFraction: 0.82, blendDuration: 0.04)
        }
    }

    private var activeSlashSuggestions: [SlashCommandSuggestion] {
        guard InstantCommandEngine.evaluate(coordinator.promptText) == nil else { return [] }
        return Array(
            InstantCommandEngine.slashSuggestions(
                for: coordinator.promptText,
                workflows: coordinator.memoryStore.workflows
            ).prefix(5)
        )
    }

    private static var usesNativeMacOS26Glass: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            return true
        }
        #endif
        return false
    }

    private var accentColor: Color {
        switch coordinator.settings.notchTint {
        case .adaptive: return Color(red: 0.04, green: 0.52, blue: 1.0) // Native macOS system blue
        case .blue: return Color(red: 0.14, green: 0.52, blue: 1.0)
        case .purple: return Color(red: 0.58, green: 0.36, blue: 0.98)
        case .green: return Color(red: 0.19, green: 0.78, blue: 0.46)
        case .rose: return Color(red: 0.98, green: 0.30, blue: 0.48)
        case .amber: return Color(red: 0.98, green: 0.64, blue: 0.14)
        }
    }

    private var glassTintColor: Color? {
        switch coordinator.settings.notchGlassStyle {
        case .liquidClear:
            return coordinator.settings.notchTint == .adaptive ? nil : accentColor.opacity(0.08)
        case .liquidGlass:
            return coordinator.settings.notchTint == .adaptive
                ? Color(red: 0.07, green: 0.08, blue: 0.12).opacity(0.20)
                : accentColor.opacity(0.14)
        case .obsidian:
            return coordinator.settings.notchTint == .adaptive
                ? Color(red: 0.02, green: 0.03, blue: 0.05).opacity(0.62)
                : accentColor.opacity(0.22)
        case .aurora:
            return accentColor.opacity(0.18)
        }
    }

    public var body: some View {
        let topInset = notchMetrics.hasPhysicalNotch ? notchMetrics.notchHeight : 0

        VStack(spacing: 0) {
            hardwareNotchIsland(topNotchInset: topInset)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .environment(\.colorScheme, .dark)
        .animation(isShown ? .spring(response: 0.34, dampingFraction: 0.82) : nil, value: adaptiveBodyHeight)
        .animation(isShown ? .spring(response: 0.34, dampingFraction: 0.82) : nil, value: cardWidth)
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: coordinator.selectedNotchTab)
        .animation(.easeOut(duration: 0.16), value: hasPromptText)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: coordinator.chatMessages.count)
        .animation(.easeOut(duration: 0.16), value: coordinator.pendingConfirmation != nil)
        .animation(.easeOut(duration: 0.16), value: coordinator.isAutomationRunning)
        .animation(.easeOut(duration: 0.16), value: coordinator.isGuidedTourActive)
        .animation(.easeOut(duration: 0.16), value: coordinator.activeWalkthroughSteps.count)
        .onAppear {
            if notchMetrics.isPresented && coordinator.notchPresentation != .hidden && coordinator.selectedNotchTab == .chat {
                isPromptFocused = true
                coordinator.noteHUDInteraction()
            }
        }
        .onChange(of: coordinator.notchPresentation) { _, newValue in
            if newValue == .hidden {
                isPromptFocused = false
                showThreadsDrawer = false
            } else if coordinator.selectedNotchTab == .chat {
                // Attach NSTextField field editor invisibly BEFORE alphaValue flips to 1
                isPromptFocused = true
            }
        }
        .onChange(of: notchMetrics.isPresented) { _, presented in
            if presented && coordinator.selectedNotchTab == .chat && !isPromptFocused {
                isPromptFocused = true
            }
        }
        .onChange(of: coordinator.selectedNotchTab) { _, newTab in
            if newTab == .chat && coordinator.notchPresentation != .hidden {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                    isPromptFocused = true
                }
            } else {
                isPromptFocused = false
            }
        }
        .onChange(of: isBusy) { wasBusy, nowBusy in
            if wasBusy && !nowBusy && coordinator.notchPresentation != .hidden && coordinator.selectedNotchTab == .chat {
                isPromptFocused = true
            }
        }
        .background {
            // Keyboard-first native macOS shortcuts while the notch window is key
            Group {
                Button("") { coordinator.selectNotchTab(.chat) }.keyboardShortcut("1", modifiers: .command)
                Button("") { coordinator.selectNotchTab(.tray) }.keyboardShortcut("2", modifiers: .command)
                Button("") { coordinator.selectNotchTab(.media) }.keyboardShortcut("3", modifiers: .command)
                Button("") { coordinator.selectNotchTab(.studio) }.keyboardShortcut("4", modifiers: .command)
                Button("") {
                    showThreadsDrawer = false
                    coordinator.selectNotchTab(.chat)
                    coordinator.startNewChat()
                    isPromptFocused = true
                }.keyboardShortcut("n", modifiers: .command)
                Button("") {
                    coordinator.selectNotchTab(.chat)
                    withAnimation(.easeOut(duration: 0.16)) {
                        showThreadsDrawer.toggle()
                    }
                }.keyboardShortcut("k", modifiers: .command)
                Button("") { onOpenSettings() }.keyboardShortcut(",", modifiers: .command)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Hardware-Merged Liquid Glass Notch Island

    private func hardwareNotchIsland(topNotchInset: CGFloat) -> some View {
        let isMergedNotch = topNotchInset > 0
        let wingBandHeight: CGFloat = isMergedNotch ? max(36, topNotchInset) : 38
        let openWidth = totalIslandWidth
        let openHeight = adaptiveBodyHeight + wingBandHeight
        let closedSize = Self.closedShellSize(
            hasPhysicalNotch: isMergedNotch,
            notchCutoutWidth: notchMetrics.notchCutoutWidth,
            notchHeight: topNotchInset
        )
        let currentWidth = (isShown || reduceMotion) ? openWidth : closedSize.width
        let currentHeight = (isShown || reduceMotion) ? openHeight : closedSize.height
        let islandShape = NotchIslandShape(
            topEarRadius: isMergedNotch ? ((isShown || reduceMotion) ? earRadius : 8) : 0,
            topCornerRadius: isMergedNotch ? 0 : ((isShown || reduceMotion) ? 24 : 14),
            bottomCornerRadius: (isShown || reduceMotion) ? 26 : (isMergedNotch ? 11 : 14)
        )

        return VStack(spacing: 0) {
            // A. Quiet Native Wing Bar (Left: Tabs | Center: Camera Cutout | Right: Borderless Toolbar Glyphs)
            notchWingBar(isMergedNotch: isMergedNotch, wingHeight: wingBandHeight)

            // B. Active Tab Surface
            Group {
                switch coordinator.selectedNotchTab {
                case .chat:
                    chatTabSurface
                case .tray:
                    NotchTrayTabView(
                        coordinator: coordinator,
                        shelfStore: coordinator.shelfStore,
                        clipboardService: coordinator.clipboardService,
                        accentColor: accentColor
                    )
                case .media:
                    mediaTabSurface
                case .studio:
                    styleStudioTabSurface
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // C. Minimal Tuck Handle
            notchBottomGrabHandle
        }
        .padding(.horizontal, earRadius)
        .frame(width: openWidth, height: openHeight, alignment: .top)
        .opacity(isShown ? 1.0 : 0.0)
        .animation(
            isShown ? .easeOut(duration: 0.16).delay(0.05) : .easeOut(duration: 0.09),
            value: isShown
        )
        .frame(width: currentWidth, height: currentHeight, alignment: .top)
        .background(
            ZStack {
                if reduceTransparency {
                    Color(red: 0.09, green: 0.09, blue: 0.11)
                        .clipShape(islandShape)
                } else {
                    LiquidGlassBackdropView(
                        style: coordinator.settings.notchGlassStyle,
                        tint: glassTintColor,
                        shape: islandShape
                    )
                    liquidOpticalUnderlay(shape: islandShape, isMergedNotch: isMergedNotch, wingHeight: wingBandHeight)
                    Color.black.opacity(isShown ? 0.0 : (isMergedNotch ? 0.98 : 0.88))
                }
            }
        )
        .overlay(
            liquidSpecularRimOverlay(shape: islandShape)
                .opacity(isShown ? 1.0 : 0.0)
        )
        .overlay {
            if isDropTargeted && isShown {
                notchDropTargetOverlay(shape: islandShape)
            }
        }
        .clipShape(islandShape)
        .modifier(NotchIslandShadowModifier(usesNativeLiquidGlass: Self.usesNativeMacOS26Glass))
        .opacity(isMergedNotch ? 1.0 : (isShown ? 1.0 : 0.0))
        .padding(.top, isMergedNotch ? 0 : 4)
        .animation(islandAnimation, value: isShown)
        .onDrop(of: [.fileURL, .image, .utf8PlainText], isTargeted: $isDropTargeted) { providers in
            handleNotchDrop(providers: providers)
        }
    }

    private func notchDropTargetOverlay(shape: NotchIslandShape) -> some View {
        ZStack {
            shape.fill(accentColor.opacity(0.16))
            shape.inset(by: 6)
                .stroke(
                    Color.white.opacity(0.55),
                    style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])
                )
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white)
                Text(coordinator.selectedNotchTab == .tray ? "Drop to park on Shelf" : "Drop to ask Kite")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.95))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black.opacity(0.45))
            )
        }
        .allowsHitTesting(false)
    }

    private func handleNotchDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolvedURL: URL?
                    if let url = item as? URL {
                        resolvedURL = url
                    } else if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let nsURL = item as? NSURL {
                        resolvedURL = nsURL as URL
                    } else if let path = item as? String {
                        resolvedURL = URL(string: path) ?? URL(fileURLWithPath: path)
                    } else {
                        resolvedURL = nil
                    }
                    guard let resolvedURL else { return }
                    Task { @MainActor in
                        if coordinator.selectedNotchTab == .tray {
                            coordinator.parkDroppedURLs([resolvedURL])
                        } else {
                            coordinator.attachDroppedURLs([resolvedURL])
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                handled = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        if let image = NSImage(data: data) {
                            if coordinator.selectedNotchTab == .tray {
                                coordinator.parkDroppedImage(image)
                            } else {
                                coordinator.attachDroppedImage(image)
                            }
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier) {
                handled = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier) { data, _ in
                    guard let data, let text = String(data: data, encoding: .utf8) else { return }
                    Task { @MainActor in
                        coordinator.attachDroppedText(text)
                    }
                }
            }
        }
        return handled
    }

    // MARK: - A. Left & Right Hardware Notch Wings

    private func notchWingBar(isMergedNotch: Bool, wingHeight: CGFloat) -> some View {
        HStack(spacing: 0) {
            // LEFT WING: Clean Apple-style segmented tab pills (SF Pro, no heavy outlines)
            HStack(spacing: 1.5) {
                ForEach(NotchTab.allCases) { tab in
                    let isSelected = coordinator.selectedNotchTab == tab
                    Button {
                        coordinator.selectNotchTab(tab)
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 10.5, weight: .medium))
                            if isSelected {
                                Text(tab.rawValue)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                            }
                        }
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.54))
                        .padding(.horizontal, isSelected ? 7.5 : 5.5)
                        .padding(.vertical, 4.5)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.14))
                                    .matchedGeometryEffect(id: "notch-tab-pill", in: tabSelectionNamespace)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(tab.rawValue)
                }
            }
            .padding(.leading, 10)
            .frame(maxWidth: .infinity, alignment: .leading)

            // CENTER: Physical MacBook Camera Cutout
            if isMergedNotch {
                Color.clear
                    .frame(width: notchMetrics.notchCutoutWidth, height: wingHeight)
            } else {
                Spacer(minLength: 8)
            }

            // RIGHT WING: Quiet native macOS borderless toolbar glyphs (soft hover wash only)
            HStack(spacing: 3) {
                Button {
                    coordinator.performNotchHaptic(.alignment)
                    coordinator.beginRegionSelect()
                } label: {
                    Image(systemName: coordinator.selectedRegion != nil ? "viewfinder.circle.fill" : "viewfinder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(coordinator.selectedRegion != nil ? accentColor : .white.opacity(0.76))
                }
                .buttonStyle(NativeToolbarIconButtonStyle(
                    isActive: coordinator.selectedRegion != nil,
                    activeTint: accentColor
                ))
                .help("Select Screen Area (\(coordinator.settings.hotkeys.regionSelect.displayString))")
                .accessibilityLabel("Select Screen Area")

                Button {
                    coordinator.toggleNotchPinned()
                } label: {
                    Image(systemName: coordinator.isNotchPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(coordinator.isNotchPinned ? .white : .white.opacity(0.72))
                        .rotationEffect(.degrees(coordinator.isNotchPinned ? 0 : 35))
                }
                .buttonStyle(NativeToolbarIconButtonStyle(
                    isActive: coordinator.isNotchPinned,
                    activeTint: accentColor
                ))
                .help(coordinator.isNotchPinned ? "Unpin Notch" : "Pin Notch Open")
                .accessibilityLabel(coordinator.isNotchPinned ? "Unpin Notch" : "Pin Notch Open")

                Button {
                    coordinator.performNotchHaptic(.alignment)
                    coordinator.isNotchPinned = false
                    coordinator.dismiss()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .buttonStyle(NativeToolbarIconButtonStyle())
                .help("Hide Notch (Esc / \(coordinator.settings.hotkeys.summon.displayString))")
                .accessibilityLabel("Hide Notch")
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: wingHeight)
    }

    // MARK: - TAB 1: Chat Surface (Clean Apple Messages / Spotlight Craft)

    private var chatTabSurface: some View {
        VStack(spacing: 0) {
            // Understated Context & Mode Strip (borderless macOS pop-up + calm secondary app label)
            HStack(spacing: 6) {
                Menu {
                    ForEach(KiteMode.allCases) { item in
                        Button {
                            coordinator.performNotchHaptic(.alignment)
                            coordinator.noteHUDInteraction()
                            coordinator.selectMode(item)
                        } label: {
                            if coordinator.mode == item {
                                Label(item.rawValue, systemImage: "checkmark")
                            } else {
                                Label(item.rawValue, systemImage: item.systemImage)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        AnimatedGeminiSparkle(
                            state: coordinator.state,
                            audioLevel: max(coordinator.inputAudioLevel, coordinator.outputAudioLevel),
                            size: 13
                        )
                        .frame(width: 15, height: 15)

                        Text(coordinator.mode.rawValue)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))

                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Switch Kite Mode")

                if !chatHeaderSubtitle.isEmpty {
                    Text("·")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.32))
                    Text(chatHeaderSubtitle)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(isBusy ? accentColor : .white.opacity(0.56))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if !coordinator.annotations.isEmpty {
                    Button("Clear highlight") {
                        coordinator.performNotchHaptic(.alignment)
                        coordinator.clearAnnotations()
                    }
                    .buttonStyle(NativeSubtleTextButtonStyle())
                }

                if !coordinator.chatThreads.isEmpty {
                    Button {
                        coordinator.performNotchHaptic(.alignment)
                        coordinator.noteHUDInteraction()
                        withAnimation(.easeOut(duration: 0.16)) {
                            showThreadsDrawer.toggle()
                        }
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(showThreadsDrawer ? accentColor : .white.opacity(0.72))
                    }
                    .buttonStyle(NativeToolbarIconButtonStyle(
                        isActive: showThreadsDrawer,
                        activeTint: accentColor
                    ))
                    .help("Saved Conversations (\(coordinator.chatThreads.count))")
                }

                if !coordinator.chatMessages.isEmpty {
                    Button {
                        coordinator.performNotchHaptic(.alignment)
                        coordinator.noteHUDInteraction()
                        showThreadsDrawer = false
                        coordinator.startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .buttonStyle(NativeToolbarIconButtonStyle())
                    .help("New Conversation")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 5)
            .padding(.bottom, 6)

            // Thread Switcher Drawer, Conversation Feed, or Calm Minimal Empty State
            if showThreadsDrawer {
                chatThreadsDrawerView
            } else if coordinator.chatMessages.isEmpty && !shouldShowTypingIndicator {
                emptyChatCanvas
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(coordinator.chatMessages.enumerated()), id: \.element.id) { idx, msg in
                                let isLatestAssistant = msg.role == .assistant && idx == coordinator.chatMessages.count - 1
                                iOSChatBubbleRow(msg, isLatestAssistant: isLatestAssistant)
                                    .id(msg.id)
                                    .transition(
                                        .asymmetric(
                                            insertion: .scale(scale: 0.94, anchor: msg.role == .user ? .bottomTrailing : .bottomLeading)
                                                .combined(with: .opacity),
                                            removal: .opacity
                                        )
                                    )
                            }

                            if shouldShowTypingIndicator {
                                iOSTypingIndicatorBubble()
                                    .id("kite-typing-indicator")
                                    .transition(.opacity)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                        .padding(.bottom, 10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .mask(
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: 8)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 10)
                        }
                    )
                    .onChange(of: coordinator.chatMessages.count) { _, _ in
                        scrollToBottom(proxy)
                    }
                    .onChange(of: coordinator.chatMessages.last?.text) { _, _ in
                        scrollToBottom(proxy)
                    }
                    .onChange(of: shouldShowTypingIndicator) { _, _ in
                        scrollToBottom(proxy)
                    }
                }
            }

            // Inline Active Controls
            if hasInlineControlCards {
                VStack(spacing: 6) {
                    if case .error(let msg) = coordinator.state {
                        errorBanner(msg)
                    }
                    if let confirmation = coordinator.pendingConfirmation {
                        safetyConfirmationCard(confirmation)
                    }
                    if coordinator.isAutomationRunning {
                        automationControlCard
                    }
                    if coordinator.isGuidedTourActive {
                        guidedTourControlCard
                    }
                    if !coordinator.activeWalkthroughSteps.isEmpty {
                        walkthroughNavigatorCard
                    }
                    if showActivityDrawer {
                        activityDrawerCard
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }

            // Inline Live Voice Bar (waveform, mute, screen-share & end controls)
            if coordinator.isLiveSessionActive {
                liveVoiceControlBar
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)
            }

            // Removable Attachment Chips (from Drag-and-Drop onto Notch)
            if !coordinator.pendingAttachments.isEmpty {
                pendingAttachmentsStrip
            }

            // Instant local math / unit conversion preview OR slash command autocomplete palette
            instantComposerAccessory

            // Clean Native Messages-Style Composer Bar
            nativeComposerBar
        }
    }

    private var pendingAttachmentsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(coordinator.pendingAttachments) { attachment in
                    HStack(spacing: 5) {
                        Image(systemName: attachment.systemImage)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                        Text(attachment.name)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.90))
                            .lineLimit(1)
                            .frame(maxWidth: 130)
                        if attachment.fileURL != nil || attachment.inlineData != nil {
                            Button {
                                coordinator.parkAttachmentOnShelf(attachment)
                            } label: {
                                Image(systemName: "tray.and.arrow.down")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.58))
                            }
                            .buttonStyle(.plain)
                            .help("Park on File Shelf")
                        }
                        Button {
                            coordinator.removeAttachment(id: attachment.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                        .help("Remove attachment")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                            )
                    )
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.top, 2)
        .padding(.bottom, 2)
    }

    private var chatThreadsDrawerView: some View {
        let filtered = coordinator.filteredChatThreads(query: threadSearchQuery)
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                    TextField("Search conversations…", text: $threadSearchQuery)
                        .textFieldStyle(.plain)
                        .focusEffectDisabled()
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                    if !threadSearchQuery.isEmpty {
                        Button {
                            threadSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                        )
                )

                Button("New") {
                    coordinator.performNotchHaptic(.alignment)
                    threadSearchQuery = ""
                    showThreadsDrawer = false
                    coordinator.startNewChat()
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)

            if filtered.isEmpty {
                VStack(spacing: 6) {
                    Spacer(minLength: 8)
                    Text("No matching conversations")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, thread in
                            let isActive = thread.id == coordinator.activeChatThreadID
                            HStack(spacing: 8) {
                                Button {
                                    coordinator.selectChatThread(id: thread.id)
                                    threadSearchQuery = ""
                                    showThreadsDrawer = false
                                } label: {
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(isActive ? accentColor : Color.white.opacity(0.18))
                                            .frame(width: 6, height: 6)
                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(thread.title)
                                                .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                                                .foregroundStyle(.white.opacity(0.94))
                                                .lineLimit(1)
                                            Text("\(thread.messages.count) msgs · \(Self.threadRelativeTime(from: thread.updatedAt))")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.white.opacity(0.46))
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    coordinator.deleteChatThread(id: thread.id)
                                    if coordinator.chatThreads.isEmpty {
                                        showThreadsDrawer = false
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.white.opacity(0.46))
                                        .frame(width: 24, height: 24)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .help("Delete Conversation")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(isActive ? accentColor.opacity(0.12) : Color.clear)

                            if idx < filtered.count - 1 {
                                Rectangle()
                                    .fill(Color.white.opacity(0.075))
                                    .frame(height: 0.5)
                                    .padding(.leading, 24)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                            )
                    )
                    .padding(.horizontal, 14)
                }
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static func threadRelativeTime(from date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 45 { return "Just now" }
        if seconds < 3600 { return "\(max(1, seconds / 60))m ago" }
        if seconds < 86_400 { return "\(max(1, seconds / 3600))h ago" }
        return "\(max(1, seconds / 86_400))d ago"
    }

    // MARK: - Calm, Minimal Empty State (Zero Cliché Halo Orbs)

    private var emptyChatCanvas: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 4)
            AnimatedGeminiSparkle(state: coordinator.state, audioLevel: 0, size: 22)
                .frame(width: 24, height: 24)
            Text(
                coordinator.activeTargetAppName.isEmpty
                    ? "Ask Kite"
                    : "Ask about \(coordinator.activeTargetAppName)"
            )
            .font(.system(size: 14.5, weight: .medium))
            .tracking(-0.15)
            .foregroundStyle(.white.opacity(0.92))
            .lineLimit(1)

            Text("Type a prompt or press \(coordinator.settings.hotkeys.dictate.displayString) to dictate")
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(.white.opacity(0.48))
                .lineLimit(1)
            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private var instantComposerAccessory: some View {
        if let instant = InstantCommandEngine.evaluate(coordinator.promptText) {
            switch instant {
            case .math(_, let formatted), .unitConversion(_, let formatted):
                HStack(spacing: 8) {
                    Image(systemName: "equal.circle.fill")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(accentColor)
                    Text(formatted)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Button("Copy") {
                        coordinator.executeInstantCommand(instant)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accentColor)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accentColor.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.32), lineWidth: 0.6)
                        )
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 2)
            default:
                EmptyView()
            }
        } else {
            let suggestions = activeSlashSuggestions
            if !suggestions.isEmpty {
                let safeIndex = min(max(slashSelectionIndex, 0), suggestions.count - 1)
                VStack(spacing: 0) {
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { idx, item in
                        let isHighlighted = idx == safeIndex
                        Button {
                            coordinator.performNotchHaptic(.alignment)
                            coordinator.promptText = item.insertionText
                            if item.isImmediateAction {
                                coordinator.submitPrompt()
                            } else {
                                isPromptFocused = true
                            }
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: item.systemImage)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(accentColor)
                                    .frame(width: 16)
                                Text(item.trigger)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.95))
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: .regular))
                                    .foregroundStyle(.white.opacity(0.62))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if isHighlighted {
                                    Text("↩")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(isHighlighted ? Color.white.opacity(0.11) : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < suggestions.count - 1 {
                            Rectangle()
                                .fill(Color.white.opacity(0.07))
                                .frame(height: 0.5)
                                .padding(.leading, 34)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.42))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                        )
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 2)
            }
        }
    }

    // MARK: - Clean Native Spotlight / Messages Composer Bar

    private var nativeComposerBar: some View {
        HStack(spacing: 6) {
            toolsMenuButton

            TextField("Message Kite…", text: $coordinator.promptText)
                .textFieldStyle(.plain)
                .focusEffectDisabled()
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(.white)
                .focused($isPromptFocused)
                .onKeyPress(.downArrow) {
                    let list = activeSlashSuggestions
                    guard !list.isEmpty else { return .ignored }
                    slashSelectionIndex = (slashSelectionIndex + 1) % list.count
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    let list = activeSlashSuggestions
                    guard !list.isEmpty else { return .ignored }
                    slashSelectionIndex = (slashSelectionIndex - 1 + list.count) % list.count
                    return .handled
                }
                .onKeyPress(.tab) {
                    let list = activeSlashSuggestions
                    guard !list.isEmpty else { return .ignored }
                    let safeIdx = min(max(slashSelectionIndex, 0), list.count - 1)
                    coordinator.promptText = list[safeIdx].insertionText
                    return .handled
                }
                .onKeyPress(.escape) {
                    let list = activeSlashSuggestions
                    guard !list.isEmpty else { return .ignored }
                    coordinator.promptText = ""
                    slashSelectionIndex = 0
                    return .handled
                }
                .onSubmit {
                    let list = activeSlashSuggestions
                    if !list.isEmpty {
                        let safeIdx = min(max(slashSelectionIndex, 0), list.count - 1)
                        let chosen = list[safeIdx]
                        coordinator.performNotchHaptic(.alignment)
                        coordinator.promptText = chosen.insertionText
                        slashSelectionIndex = 0
                        if chosen.isImmediateAction {
                            coordinator.submitPrompt()
                        }
                        return
                    }
                    showThreadsDrawer = false
                    coordinator.performNotchHaptic(.alignment)
                    coordinator.submitPrompt()
                }
                .onChange(of: coordinator.promptText) { _, _ in
                    slashSelectionIndex = 0
                    coordinator.noteHUDInteraction()
                }

            if coordinator.selectedRegion != nil {
                selectedRegionBadge
            }

            micButton
            sendOrStopButton
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(isPromptFocused ? 0.11 : 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isPromptFocused ? Color.white.opacity(0.24) : Color.white.opacity(0.11),
                            lineWidth: 0.65
                        )
                )
        )
        .animation(.easeOut(duration: 0.15), value: isPromptFocused)
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    // MARK: - TAB 2: Native macOS Media & Quick Actions

    private var liveVoiceControlBar: some View {
        let level = coordinator.isLiveMicMuted ? 0.0 : max(coordinator.inputAudioLevel, coordinator.outputAudioLevel)
        let activeColor = coordinator.outputAudioLevel > coordinator.inputAudioLevel
            ? GoogleGeminiPalette.green
            : GoogleGeminiPalette.blue
        return HStack(spacing: 9) {
            LiveVoiceInlineWaveform(
                level: level,
                color: coordinator.isLiveMicMuted ? .white.opacity(0.32) : activeColor,
                active: !coordinator.isLiveMicMuted
            )

            Text(
                coordinator.isLiveMicMuted
                    ? "Mic muted"
                    : (coordinator.liveInputCaption.isEmpty ? "Live Voice active" : coordinator.liveInputCaption)
            )
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.88))
            .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                coordinator.toggleLiveMicMuted()
            } label: {
                Image(systemName: coordinator.isLiveMicMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(coordinator.isLiveMicMuted ? GoogleGeminiPalette.yellow : .white.opacity(0.82))
            }
            .buttonStyle(NativeToolbarIconButtonStyle(
                size: 24,
                isActive: coordinator.isLiveMicMuted,
                activeTint: GoogleGeminiPalette.yellow
            ))
            .help(coordinator.isLiveMicMuted ? "Unmute Microphone" : "Mute Microphone")

            Button {
                coordinator.performNotchHaptic(.alignment)
                coordinator.toggleLiveScreenShare()
            } label: {
                Image(systemName: coordinator.isLiveScreenShareEnabled ? "eye.fill" : "eye.slash")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(coordinator.isLiveScreenShareEnabled ? accentColor : .white.opacity(0.58))
            }
            .buttonStyle(NativeToolbarIconButtonStyle(
                size: 24,
                isActive: coordinator.isLiveScreenShareEnabled,
                activeTint: accentColor
            ))
            .help(coordinator.isLiveScreenShareEnabled ? "Pause Screen Share" : "Share Screen")

            Button {
                coordinator.performNotchHaptic(.generic)
                coordinator.stopLiveSession()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 22)
                    .background(Capsule().fill(GoogleGeminiPalette.red.opacity(0.86)))
            }
            .buttonStyle(.plain)
            .help("End Live Voice")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(activeColor.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(activeColor.opacity(0.28), lineWidth: 0.65)
                )
        )
    }

    private var mediaTabSurface: some View {
        NotchMediaTabView(
            coordinator: coordinator,
            mediaService: coordinator.mediaService,
            focusTimer: coordinator.focusTimer,
            calendarService: coordinator.calendarService,
            accentColor: accentColor
        )
    }

    // MARK: - TAB 3: Authentic macOS Control Center / System Settings Style Tab

    private var styleStudioTabSurface: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                // Row 1: Glass Material
                nativePreferenceRow(label: "Glass") {
                    nativeSegmentedControl(
                        items: NotchGlassStyle.allCases,
                        selection: $coordinator.settings.notchGlassStyle,
                        title: \.shortLabel
                    )
                }
                rowSeparator

                // Row 2: Accent Tint
                nativePreferenceRow(label: "Tint") {
                    HStack(spacing: 8) {
                        ForEach(NotchTintPreset.allCases) { preset in
                            let selected = coordinator.settings.notchTint == preset
                            Button {
                                coordinator.performNotchHaptic(.alignment)
                                withAnimation(.easeOut(duration: 0.16)) {
                                    coordinator.settings.notchTint = preset
                                }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(tintSwatchColor(preset))
                                        .frame(width: 14, height: 14)
                                    if selected {
                                        Circle()
                                            .strokeBorder(Color.white, lineWidth: 1.5)
                                            .frame(width: 20, height: 20)
                                    }
                                }
                                .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.plain)
                            .help(preset.rawValue)
                        }
                    }
                }
                rowSeparator

                // Row 3: Notch Width
                nativePreferenceRow(label: "Width") {
                    nativeSegmentedControl(
                        items: NotchSizePreset.allCases,
                        selection: $coordinator.settings.notchSize,
                        title: \.rawValue
                    )
                }
                rowSeparator

                // Row 4: Spring Motion
                nativePreferenceRow(label: "Motion") {
                    nativeSegmentedControl(
                        items: NotchAnimationStyle.allCases,
                        selection: $coordinator.settings.notchAnimationStyle,
                        title: \.rawValue
                    )
                }
                rowSeparator

                // Row 5: Gemini Model
                nativePreferenceRow(label: "Model") {
                    Menu {
                        ForEach(AppSettings.suggestedActionModels, id: \.self) { model in
                            Button {
                                coordinator.performNotchHaptic(.alignment)
                                coordinator.settings.actionModel = model
                            } label: {
                                if coordinator.settings.actionModel == model {
                                    Label(model, systemImage: "checkmark")
                                } else {
                                    Text(model)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(shortModelLabel(coordinator.settings.actionModel))
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(.white.opacity(0.90))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.09))
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                rowSeparator

                // Row 6: Auto-hide when cursor leaves (Default ON — replaces seconds countdown!)
                nativePreferenceRow(label: "Auto-hide on hover leave") {
                    Toggle("", isOn: $coordinator.settings.autoHideOnHoverLeave)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .tint(accentColor)
                }
                rowSeparator

                // Row 7: Cursor Bubble · Live Notch · Speak Replies · Haptics compact native toggles
                VStack(spacing: 8) {
                    HStack(spacing: 16) {
                        compactSwitch("Cursor bubble", isOn: $coordinator.settings.showCursorSpeechBubble)
                        Spacer(minLength: 8)
                        compactSwitch("Live notch", isOn: $coordinator.settings.enableLiveNotchActivity)
                    }
                    HStack(spacing: 16) {
                        compactSwitch("Speak replies", isOn: $coordinator.settings.speakResponsesAloud)
                        Spacer(minLength: 8)
                        compactSwitch("Haptics", isOn: $coordinator.settings.enableNotchHaptics)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                    )
            )
            .padding(.horizontal, 14)
            .padding(.top, 6)

            Spacer(minLength: 4)

            HStack {
                Spacer()
                Button("Open Kite Settings…") {
                    coordinator.performNotchHaptic(.alignment)
                    onOpenSettings()
                }
                .buttonStyle(NativeSubtleTextButtonStyle())
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
        }
    }

    private func nativePreferenceRow<Control: View>(
        label: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(.white.opacity(0.86))
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7.5)
    }

    private var rowSeparator: some View {
        Rectangle()
            .fill(Color.white.opacity(0.075))
            .frame(height: 0.5)
            .padding(.leading, 12)
    }

    private func nativeSegmentedControl<T: Identifiable & Hashable>(
        items: [T],
        selection: Binding<T>,
        title: KeyPath<T, String>
    ) -> some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = selection.wrappedValue == item
                Button {
                    coordinator.performNotchHaptic(.alignment)
                    withAnimation(.easeOut(duration: 0.16)) {
                        selection.wrappedValue = item
                    }
                } label: {
                    Text(item[keyPath: title])
                        .font(.system(size: 11, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.62))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? Color.white.opacity(0.18) : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.22))
        )
    }

    private func compactSwitch(_ label: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(accentColor)
        }
    }

    // MARK: - Bottom Subtle Notch Grab Handle

    private var notchBottomGrabHandle: some View {
        Button {
            coordinator.performNotchHaptic(.alignment)
            coordinator.isNotchPinned = false
            coordinator.dismiss()
        } label: {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.22))
                .frame(width: 34, height: 3)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Hide Notch")
    }

    // MARK: - Optical Liquid Glass Underlay & Subtle Edge Catchlight

    private func liquidOpticalUnderlay(
        shape: NotchIslandShape,
        isMergedNotch: Bool,
        wingHeight: CGFloat
    ) -> some View {
        ZStack(alignment: .top) {
            if coordinator.settings.notchGlassStyle == .aurora || isActivelyEngaged {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isShown)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let dx = 0.5 + 0.20 * sin(t * 0.50)
                    let dy = 0.18 + 0.08 * cos(t * 0.38)
                    RadialGradient(
                        colors: [
                            accentColor.opacity(coordinator.settings.notchGlassStyle == .aurora ? 0.22 : 0.14),
                            Color(red: 0.45, green: 0.30, blue: 0.90).opacity(0.08),
                            Color.clear
                        ],
                        center: UnitPoint(x: dx, y: dy),
                        startRadius: 8,
                        endRadius: cardWidth * 0.60
                    )
                }
            } else if coordinator.settings.notchGlassStyle == .obsidian {
                Color(red: 0.03, green: 0.035, blue: 0.055).opacity(0.56)
            } else if coordinator.settings.notchGlassStyle == .liquidGlass {
                Color.black.opacity(0.20)
            } else {
                Color.black.opacity(0.11)
            }

            if isMergedNotch {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.95), location: 0.00),
                        .init(color: Color.black.opacity(0.75), location: 0.58),
                        .init(color: Color.clear, location: 1.00)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: wingHeight + 12)
            }
        }
        .clipShape(shape)
    }

    private func liquidSpecularRimOverlay(shape: NotchIslandShape) -> some View {
        shape.strokeBorder(
            LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.28), location: 0.00),
                    .init(color: Color.white.opacity(0.10), location: 0.35),
                    .init(color: Color.white.opacity(0.06), location: 0.72),
                    .init(color: Color.white.opacity(0.18), location: 1.00)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            lineWidth: 0.75
        )
    }

    private func tintSwatchColor(_ preset: NotchTintPreset) -> Color {
        switch preset {
        case .adaptive: return Color.white.opacity(0.86)
        case .blue: return Color(red: 0.14, green: 0.52, blue: 1.0)
        case .purple: return Color(red: 0.58, green: 0.36, blue: 0.98)
        case .green: return Color(red: 0.19, green: 0.78, blue: 0.46)
        case .rose: return Color(red: 0.98, green: 0.30, blue: 0.48)
        case .amber: return Color(red: 0.98, green: 0.64, blue: 0.14)
        }
    }

    private func shortModelLabel(_ model: String) -> String {
        model
            .replacingOccurrences(of: "gemini-", with: "")
            .replacingOccurrences(of: "-preview-10-2025", with: "")
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        if shouldShowTypingIndicator {
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo("kite-typing-indicator", anchor: .bottom)
            }
        } else if let lastID = coordinator.chatMessages.last?.id {
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo(lastID, anchor: .bottom)
            }
        }
    }

    // MARK: - Authentic Apple Messages Bubbles

    @ViewBuilder
    private func iOSChatBubbleRow(_ msg: KiteChatMessage, isLatestAssistant: Bool) -> some View {
        if msg.role == .user {
            userChatBubble(
                msg.text,
                attachmentNames: msg.attachmentNames,
                attachmentThumbnails: msg.attachmentThumbnails
            )
        } else {
            assistantChatBubble(msg, isLatestAssistant: isLatestAssistant)
        }
    }

    private func userChatBubble(
        _ text: String,
        attachmentNames: [String] = [],
        attachmentThumbnails: [Data] = []
    ) -> some View {
        let shape = UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: 17, bottomLeading: 17, bottomTrailing: 5, topTrailing: 17),
            style: .continuous
        )
        return HStack {
            Spacer(minLength: 68)
            VStack(alignment: .trailing, spacing: 4) {
                if !attachmentThumbnails.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(Array(attachmentThumbnails.enumerated()), id: \.offset) { _, data in
                            if let img = NSImage(data: data) {
                                Image(nsImage: img)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 68, height: 50)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                                    )
                            }
                        }
                    }
                }
                if !attachmentNames.isEmpty && attachmentThumbnails.count < attachmentNames.count {
                    HStack(spacing: 4) {
                        ForEach(attachmentNames, id: \.self) { name in
                            HStack(spacing: 3) {
                                Image(systemName: "paperclip")
                                    .font(.system(size: 9, weight: .medium))
                                Text(name)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white.opacity(0.82))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.12))
                            )
                        }
                    }
                }
                Text(text)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.white)
                    .lineSpacing(2)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8.5)
                    .background(shape.fill(accentColor))
                    .textSelection(.enabled)
            }
        }
    }

    private func assistantChatBubble(_ msg: KiteChatMessage, isLatestAssistant: Bool) -> some View {
        let bubbleShape = UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: 17, bottomLeading: 5, bottomTrailing: 17, topTrailing: 17),
            style: .continuous
        )
        return HStack(alignment: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 8) {
                    if !msg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        MarkdownMessageView(text: msg.text, accentColor: accentColor)
                    }

                    if let rect = msg.highlightRect, msg.tourStops.isEmpty, msg.walkthroughSteps.isEmpty {
                        Button {
                            coordinator.performNotchHaptic(.alignment)
                            coordinator.focusHighlight(rect: rect, label: msg.highlightLabel)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "scope")
                                    .font(.system(size: 10, weight: .medium))
                                Text(msg.highlightLabel ?? "Show on Screen")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(accentColor)
                        }
                        .buttonStyle(.plain)
                    }

                    if !msg.tourStops.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(msg.tourStops.enumerated()), id: \.element.id) { idx, stop in
                                tourSlideRow(stop, index: idx)
                            }
                        }
                    }

                    if !msg.walkthroughSteps.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(msg.walkthroughSteps.enumerated()), id: \.element.id) { idx, step in
                                walkthroughStepRow(step, index: idx, allSteps: msg.walkthroughSteps)
                            }
                        }
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 9.5)
                .background(
                    bubbleShape
                        .fill(Color.white.opacity(0.11))
                        .overlay(bubbleShape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
                )

                if isLatestAssistant && !msg.text.isEmpty {
                    latestAssistantQuickActions(msg.text)
                }
            }
            Spacer(minLength: 36)
        }
    }

    private func tourSlideRow(_ stop: GuidedTourStop, index: Int) -> some View {
        let isActive = coordinator.activeHighlightedSlideID == stop.id
        let cardShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            coordinator.performNotchHaptic(.alignment)
            coordinator.focusTourStop(stop)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isActive ? .white : .white.opacity(0.75))
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(isActive ? accentColor : Color.white.opacity(0.14)))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(stop.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                    Text(stop.callout)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isActive ? accentColor : .white.opacity(0.40))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                cardShape
                    .fill(isActive ? accentColor.opacity(0.18) : Color.black.opacity(0.18))
                    .overlay(cardShape.strokeBorder(isActive ? accentColor.opacity(0.50) : Color.white.opacity(0.07), lineWidth: 0.6))
            )
        }
        .buttonStyle(.plain)
    }

    private func walkthroughStepRow(_ step: WalkthroughStep, index: Int, allSteps: [WalkthroughStep]) -> some View {
        let isActive = !coordinator.activeWalkthroughSteps.isEmpty && coordinator.currentWalkthroughIndex == index
        let cardShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            coordinator.performNotchHaptic(.alignment)
            coordinator.focusWalkthroughStep(at: index, in: allSteps)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text("\(step.stepNumber)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isActive ? .white : .white.opacity(0.75))
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(isActive ? GoogleGeminiPalette.green : Color.white.opacity(0.14)))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                    Text(step.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isActive ? GoogleGeminiPalette.green : .white.opacity(0.40))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                cardShape
                    .fill(isActive ? GoogleGeminiPalette.green.opacity(0.16) : Color.black.opacity(0.18))
                    .overlay(cardShape.strokeBorder(isActive ? GoogleGeminiPalette.green.opacity(0.45) : Color.white.opacity(0.07), lineWidth: 0.6))
            )
        }
        .buttonStyle(.plain)
    }

    private func latestAssistantQuickActions(_ text: String) -> some View {
        HStack(spacing: 10) {
            if !coordinator.activeTargetAppName.isEmpty {
                Button {
                    coordinator.performNotchHaptic(.alignment)
                    coordinator.insertLastResponseIntoActiveApp()
                } label: {
                    Label("Insert", systemImage: "text.insert")
                }
                .buttonStyle(NativeSubtleTextButtonStyle())
            }

            Button {
                coordinator.performNotchHaptic(.alignment)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .buttonStyle(NativeSubtleTextButtonStyle())

            Button {
                coordinator.performNotchHaptic(.alignment)
                coordinator.toggleSpeakCurrentResponse()
            } label: {
                Image(systemName: coordinator.isSpeakingReply ? "speaker.wave.3.fill" : "speaker.wave.2")
                    .foregroundStyle(coordinator.isSpeakingReply ? accentColor : .white.opacity(0.55))
            }
            .buttonStyle(NativeSubtleTextButtonStyle())
            .help("Read aloud")
        }
        .padding(.leading, 4)
    }

    // MARK: - Composer Controls (Borderless Native Glyphs)

    private var selectedRegionBadge: some View {
        Menu {
            Button {
                coordinator.snapSelectedRegionToShelf()
            } label: {
                Label("Snap to File Shelf", systemImage: "tray.and.arrow.down")
            }
            Button {
                coordinator.extractTextFromSelectedRegion()
            } label: {
                Label("Extract Text (OCR)", systemImage: "text.viewfinder")
            }
            Divider()
            Button {
                coordinator.clearAnnotations()
            } label: {
                Label("Clear Area", systemImage: "xmark")
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 10))
                Text("Area")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(accentColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accentColor.opacity(0.18)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Selected area actions")
    }

    private var micButton: some View {
        let micActive = coordinator.mode == .liveVoice ? coordinator.isLiveSessionActive : coordinator.isDictating
        return Button {
            coordinator.performNotchHaptic(.alignment)
            coordinator.noteHUDInteraction()
            if coordinator.mode == .liveVoice {
                coordinator.toggleLiveSession()
            } else {
                coordinator.toggleDictation()
            }
        } label: {
            Image(systemName: micActive ? "mic.fill" : "mic")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(
                    micActive
                        ? (coordinator.isDictating ? GoogleGeminiPalette.red : accentColor)
                        : .white.opacity(0.62)
                )
        }
        .buttonStyle(NativeToolbarIconButtonStyle(
            isActive: micActive,
            activeTint: coordinator.isDictating ? GoogleGeminiPalette.red : accentColor
        ))
        .help(coordinator.mode == .liveVoice ? "Toggle Live Voice" : "Dictate (\(coordinator.settings.hotkeys.dictate.displayString))")
    }

    private var toolsMenuButton: some View {
        Menu {
            if !coordinator.memoryStore.workflows.isEmpty {
                Section("Workflows") {
                    ForEach(coordinator.memoryStore.workflows) { wf in
                        Button {
                            coordinator.noteHUDInteraction()
                            coordinator.runWorkflow(wf)
                        } label: {
                            Label("\(wf.name) (/\(wf.trigger))", systemImage: "bolt")
                        }
                    }
                }
                Divider()
            }
            Button {
                coordinator.beginRegionSelect()
            } label: {
                Label("Select Screen Area (\(coordinator.settings.hotkeys.regionSelect.displayString))", systemImage: "viewfinder")
            }
            if coordinator.selectedRegion != nil {
                Button {
                    coordinator.snapSelectedRegionToShelf()
                } label: {
                    Label("Snap Area to File Shelf", systemImage: "tray.and.arrow.down")
                }
                Button {
                    coordinator.extractTextFromSelectedRegion()
                } label: {
                    Label("Extract Text from Area (OCR)", systemImage: "text.viewfinder")
                }
            }
            if coordinator.isLiveSessionActive {
                Button {
                    coordinator.toggleLiveScreenShare()
                } label: {
                    Label(
                        coordinator.isLiveScreenShareEnabled ? "Pause Live Screen Share" : "Resume Live Screen Share",
                        systemImage: coordinator.isLiveScreenShareEnabled ? "eye.slash" : "eye"
                    )
                }
            }
            if !coordinator.annotations.isEmpty || !coordinator.cursorBubbleText.isEmpty {
                Button {
                    coordinator.dismissBubbleAndHighlights()
                } label: {
                    Label("Clear Highlights (Esc)", systemImage: "eraser")
                }
            }
            Button {
                coordinator.noteHUDInteraction()
                withAnimation(.easeOut(duration: 0.18)) {
                    showActivityDrawer.toggle()
                }
            } label: {
                Label(showActivityDrawer ? "Hide Activity Log" : "Activity Log", systemImage: "list.bullet")
            }
            Divider()
            Button(action: onOpenSettings) {
                Label("Settings…", systemImage: "gearshape")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 24, height: 24)
        .help("Workflows & Tools")
    }

    @ViewBuilder
    private var sendOrStopButton: some View {
        if isBusy {
            Button {
                coordinator.performNotchHaptic(.generic)
                coordinator.emergencyStop()
            } label: {
                Image(systemName: "stop.circle.fill")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(GoogleGeminiPalette.red)
            }
            .buttonStyle(.plain)
            .help("Stop (\(coordinator.settings.hotkeys.emergencyAbort.displayString))")
        } else {
            Button {
                coordinator.performNotchHaptic(.alignment)
                coordinator.submitPrompt()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(canSubmitPrompt ? accentColor : .white.opacity(0.24))
            }
            .buttonStyle(.plain)
            .disabled(!canSubmitPrompt)
        }
    }

    // MARK: - Inline Sub-Cards

    private func errorBanner(_ msg: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(GoogleGeminiPalette.red)
                .font(.system(size: 11.5))
            Text(msg)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer()
            Button {
                coordinator.state = .summoned
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(GoogleGeminiPalette.red.opacity(0.20))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(GoogleGeminiPalette.red.opacity(0.40), lineWidth: 0.6))
        )
    }

    private var automationControlCard: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(coordinator.isAutomationPaused ? GoogleGeminiPalette.yellow : GoogleGeminiPalette.green)
                .frame(width: 6, height: 6)

            VStack(alignment: .leading, spacing: 1) {
                Text(
                    coordinator.isAutomationPaused
                        ? "Paused · Step \(max(1, coordinator.activeAutomationStep)) of \(coordinator.settings.maxAgentSteps)"
                        : "Step \(max(1, coordinator.activeAutomationStep)) of \(coordinator.settings.maxAgentSteps)"
                )
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)

                if !coordinator.automationStepSummary.isEmpty {
                    Text(coordinator.automationStepSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(1)
                }
            }

            Spacer()

            if coordinator.isAutomationPaused {
                Button("Step") { coordinator.stepAutomationOnce() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("Resume") { coordinator.resumeAutomation() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .tint(accentColor)
            } else {
                Button("Pause") { coordinator.pauseAutomation() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            Button {
                coordinator.emergencyStop()
            } label: {
                Image(systemName: "stop.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(GoogleGeminiPalette.red)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
    }

    private var guidedTourControlCard: some View {
        HStack(spacing: 8) {
            Text("\(coordinator.guidedTourIndex + 1)/\(max(1, coordinator.guidedTourTotal))")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(accentColor)

            Text(coordinator.guidedTourCurrentTitle)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.90))
                .lineLimit(1)

            Spacer()

            Button("Next") { coordinator.skipToNextTourStop() }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .tint(accentColor)

            Button {
                coordinator.stopGuidedTour(returnToCursor: true)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.60))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
    }

    private var walkthroughNavigatorCard: some View {
        let total = coordinator.activeWalkthroughSteps.count
        let idx = min(max(coordinator.currentWalkthroughIndex, 0), max(0, total - 1))
        let step = coordinator.activeWalkthroughSteps[idx]

        return HStack(spacing: 8) {
            Text("Step \(step.stepNumber) of \(total)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(GoogleGeminiPalette.green)

            Text(step.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer()

            Button {
                coordinator.previousWalkthroughStep()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(idx > 0 ? .white : .white.opacity(0.30))
            }
            .buttonStyle(.plain)
            .disabled(idx == 0)

            Button(idx + 1 < total ? "Next" : "Done") {
                coordinator.nextWalkthroughStep()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
            .tint(idx + 1 < total ? accentColor : GoogleGeminiPalette.green)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
    }

    private var activityDrawerCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Activity")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                if coordinator.sessionRequestCount > 0 {
                    Text("\(coordinator.sessionTotalTokens) tok · \(coordinator.lastResponseLatencyMs)ms")
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.46))
                }
                Spacer()
                Button {
                    showActivityDrawer = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.50))
                }
                .buttonStyle(.plain)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(coordinator.activityLog.suffix(15)) { entry in
                        HStack(alignment: .top, spacing: 6) {
                            Text(entry.role.rawValue)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(roleColor(entry.role))
                                .frame(width: 44, alignment: .leading)
                            Text(entry.text)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.84))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .frame(maxHeight: 100)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.28)))
    }

    private func safetyConfirmationCard(_ confirmation: ActionConfirmation) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 15))
                .foregroundStyle(GoogleGeminiPalette.yellow)

            VStack(alignment: .leading, spacing: 1) {
                Text("Approve Action")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text("\(confirmation.summary) — \(confirmation.reason)")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(2)
            }

            Spacer()

            Button("Deny") {
                coordinator.resolveConfirmation(approved: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Allow") {
                coordinator.resolveConfirmation(approved: true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(accentColor)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.32))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(GoogleGeminiPalette.yellow.opacity(0.45), lineWidth: 0.7))
        )
    }

    // MARK: - Helpers

    private var hasInlineControlCards: Bool {
        if case .error = coordinator.state { return true }
        return coordinator.pendingConfirmation != nil
            || coordinator.isAutomationRunning
            || coordinator.isGuidedTourActive
            || !coordinator.activeWalkthroughSteps.isEmpty
            || showActivityDrawer
    }

    private var shouldShowTypingIndicator: Bool {
        guard isBusy else { return false }
        if let last = coordinator.chatMessages.last, last.role == .assistant, !last.text.isEmpty {
            return false
        }
        return true
    }

    private var chatHeaderSubtitle: String {
        if coordinator.isGuidedTourActive {
            return "Spot \(coordinator.guidedTourIndex + 1) of \(max(1, coordinator.guidedTourTotal))"
        }
        if coordinator.isDictating {
            return "Listening…"
        }
        if isBusy {
            return coordinator.state.statusLabel
        }
        return coordinator.activeTargetAppName
    }

    private var hasPromptText: Bool {
        !coordinator.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSubmitPrompt: Bool {
        hasPromptText || !coordinator.pendingAttachments.isEmpty
    }

    private var isBusy: Bool {
        switch coordinator.state {
        case .thinking, .acting:
            return true
        default:
            return false
        }
    }

    private var isActivelyEngaged: Bool {
        isBusy || coordinator.isDictating || coordinator.isLiveSessionActive || coordinator.isGuidedTourActive
    }

    private func roleColor(_ role: ActivityEntry.Role) -> Color {
        switch role {
        case .user: return .white
        case .gemini: return GoogleGeminiPalette.blue
        case .action: return GoogleGeminiPalette.green
        case .system: return GoogleGeminiPalette.yellow
        }
    }
}

// MARK: - Authentic Hardware-Merged Concave-Ear MacBook Notch Shape

public struct NotchIslandShape: InsettableShape {
    public var topEarRadius: CGFloat
    public var topCornerRadius: CGFloat
    public var bottomCornerRadius: CGFloat
    public var insetAmount: CGFloat = 0

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topEarRadius, bottomCornerRadius) }
        set {
            topEarRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    public init(
        topEarRadius: CGFloat = 16,
        topCornerRadius: CGFloat = 0,
        bottomCornerRadius: CGFloat = 26
    ) {
        self.topEarRadius = topEarRadius
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
    }

    public func inset(by amount: CGFloat) -> NotchIslandShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    public func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard r.width > 4, r.height > 4 else { return Path() }

        if topEarRadius <= 0.5 {
            return UnevenRoundedRectangle(
                cornerRadii: .init(
                    topLeading: max(0, topCornerRadius - insetAmount),
                    bottomLeading: max(0, bottomCornerRadius - insetAmount),
                    bottomTrailing: max(0, bottomCornerRadius - insetAmount),
                    topTrailing: max(0, topCornerRadius - insetAmount)
                ),
                style: .continuous
            ).path(in: r)
        }

        let ear = min(topEarRadius, r.width * 0.14, r.height * 0.25)
        let bot = min(max(0, bottomCornerRadius - insetAmount), (r.width - ear * 2) * 0.45, r.height * 0.45)

        let leftBodyX = r.minX + ear
        let rightBodyX = r.maxX - ear

        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addQuadCurve(
            to: CGPoint(x: leftBodyX, y: r.minY + ear),
            control: CGPoint(x: leftBodyX, y: r.minY)
        )
        path.addLine(to: CGPoint(x: leftBodyX, y: r.maxY - bot))
        path.addQuadCurve(
            to: CGPoint(x: leftBodyX + bot, y: r.maxY),
            control: CGPoint(x: leftBodyX, y: r.maxY)
        )
        path.addLine(to: CGPoint(x: rightBodyX - bot, y: r.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rightBodyX, y: r.maxY - bot),
            control: CGPoint(x: rightBodyX, y: r.maxY)
        )
        path.addLine(to: CGPoint(x: rightBodyX, y: r.minY + ear))
        path.addQuadCurve(
            to: CGPoint(x: r.maxX, y: r.minY),
            control: CGPoint(x: rightBodyX, y: r.minY)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Native macOS Media & Spotlight-Clean Workflows Tab

private struct NotchMediaTabView: View {
    @ObservedObject var coordinator: KiteCoordinator
    @ObservedObject var mediaService: MediaNowPlayingService
    @ObservedObject var focusTimer: FocusTimerService
    @ObservedObject var calendarService: UpNextCalendarService
    let accentColor: Color

    var body: some View {
        VStack(spacing: 8) {
            // Native macOS Now Playing Widget
            nowPlayingRow
                .padding(.horizontal, 14)
                .padding(.top, 5)

            // Focus / Pomodoro Countdown Timer (syncs live into idle notch wings!)
            focusTimerRow
                .padding(.horizontal, 14)

            // Up Next Calendar Event Strip (permission-gated)
            upNextCalendarRow
                .padding(.horizontal, 14)

            // Clean Spotlight-Style Action & Workflow List
            VStack(spacing: 0) {
                actionListRow(icon: "mic", title: "Dictate to Kite", shortcut: coordinator.settings.hotkeys.dictate.displayString) {
                    coordinator.selectNotchTab(.chat)
                    coordinator.toggleDictation()
                }
                rowLine
                actionListRow(icon: "viewfinder", title: "Select Screen Area", shortcut: coordinator.settings.hotkeys.regionSelect.displayString) {
                    coordinator.selectNotchTab(.chat)
                    coordinator.beginRegionSelect()
                }
                ForEach(coordinator.memoryStore.workflows.prefix(1)) { wf in
                    rowLine
                    actionListRow(icon: "bolt", title: wf.name, shortcut: "/\(wf.trigger)") {
                        coordinator.selectNotchTab(.chat)
                        coordinator.runWorkflow(wf)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                    )
            )
            .padding(.horizontal, 14)

            Spacer(minLength: 2)
        }
        .onAppear {
            mediaService.refresh()
            calendarService.refresh()
        }
    }

    private var focusTimerRow: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.14), lineWidth: 2)
                    .frame(width: 24, height: 24)
                if focusTimer.totalSeconds > 0 {
                    Circle()
                        .trim(from: 0, to: CGFloat(focusTimer.progress))
                        .stroke(GoogleGeminiPalette.yellow, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 24, height: 24)
                }
                Image(systemName: "timer")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(focusTimer.isActive ? GoogleGeminiPalette.yellow : .white.opacity(0.75))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(focusTimer.remainingSeconds > 0 ? focusTimer.formattedRemaining : "Focus Timer")
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.94))
                Text(
                    focusTimer.isActive
                        ? "\(focusTimer.label) · Running"
                        : (focusTimer.isPaused ? "\(focusTimer.label) · Paused" : "Shows live in idle notch")
                )
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.48))
                .lineLimit(1)
            }

            Spacer(minLength: 6)

            if focusTimer.remainingSeconds > 0 {
                HStack(spacing: 4) {
                    Button {
                        coordinator.performNotchHaptic(.alignment)
                        focusTimer.togglePauseResume()
                    } label: {
                        Image(systemName: focusTimer.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(NativeToolbarIconButtonStyle(size: 24))
                    .help(focusTimer.isRunning ? "Pause Timer" : "Resume Timer")

                    Button {
                        coordinator.performNotchHaptic(.alignment)
                        focusTimer.reset()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .buttonStyle(NativeToolbarIconButtonStyle(size: 24))
                    .help("Reset Timer")
                }
            } else {
                HStack(spacing: 4) {
                    ForEach([5, 15, 25], id: \.self) { mins in
                        Button("\(mins)m") {
                            coordinator.performNotchHaptic(.alignment)
                            focusTimer.start(minutes: mins, label: mins == 5 ? "Break" : "Focus")
                        }
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.10))
                        )
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                )
        )
    }

    private var upNextCalendarRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "calendar")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(calendarService.nextEvent != nil ? accentColor : .white.opacity(0.65))
                .frame(width: 24, height: 24)

            if !calendarService.authorizationGranted {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Up Next")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("Connect Calendar for meetings")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.46))
                }
                Spacer(minLength: 6)
                Button("Enable") {
                    coordinator.performNotchHaptic(.alignment)
                    calendarService.requestAccessAndRefresh()
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
            } else if let event = calendarService.nextEvent {
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(1)
                    Text("\(event.relativeStartText()) · \(event.calendarName)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if let url = event.joinURL {
                    Button("Join") {
                        coordinator.performNotchHaptic(.generic)
                        NSWorkspace.shared.open(url)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(accentColor))
                    .buttonStyle(.plain)
                }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Up Next")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                    Text("No events in the next 4 hours")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 6)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                )
        )
    }

    private var rowLine: some View {
        Rectangle()
            .fill(Color.white.opacity(0.075))
            .frame(height: 0.5)
            .padding(.leading, 36)
    }

    private var nowPlayingRow: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                if let artData = mediaService.snapshot?.artworkData,
                   let img = NSImage(data: artData) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                        )
                    if mediaService.snapshot?.isPlaying == true {
                        Circle()
                            .fill(Color.black.opacity(0.65))
                            .frame(width: 18, height: 18)
                            .overlay(
                                Image(systemName: "waveform")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(GoogleGeminiPalette.green)
                            )
                            .offset(x: 3, y: 3)
                    }
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 48, height: 48)
                    if mediaService.snapshot?.isPlaying == true {
                        AnimatedNotchSpectrumBars()
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(.white.opacity(0.76))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 2.5) {
                if let track = mediaService.snapshot {
                    Text(track.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track.artist.isEmpty ? track.appName : "\(track.artist) · \(track.appName)")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.56))
                        .lineLimit(1)
                    if track.durationSeconds > 0 {
                        HStack(spacing: 6) {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule(style: .continuous)
                                        .fill(Color.white.opacity(0.16))
                                    Capsule(style: .continuous)
                                        .fill(Color.white.opacity(0.86))
                                        .frame(width: max(2, geo.size.width * CGFloat(track.progress)))
                                }
                            }
                            .frame(height: 2.5)
                            Text("\(track.formattedPosition) / \(track.formattedDuration)")
                                .font(.system(size: 9.5, weight: .regular).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.46))
                        }
                        .padding(.top, 2)
                    }
                } else {
                    Text("Not Playing")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.86))
                    Text("Spotify & Music controls appear here")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            // Pure borderless Apple media transport glyphs
            HStack(spacing: 4) {
                Button {
                    coordinator.performNotchHaptic(.alignment)
                    mediaService.performCommand("previous")
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.82))
                }
                .buttonStyle(NativeToolbarIconButtonStyle(size: 28))
                .accessibilityLabel("Previous Track")

                Button {
                    coordinator.performNotchHaptic(.generic)
                    mediaService.performCommand("play_pause")
                } label: {
                    Image(systemName: mediaService.snapshot?.isPlaying == true ? "pause.fill" : "play.fill")
                        .font(.system(size: 15.5, weight: .regular))
                        .foregroundStyle(.white)
                }
                .buttonStyle(NativeToolbarIconButtonStyle(size: 32))
                .accessibilityLabel(mediaService.snapshot?.isPlaying == true ? "Pause" : "Play")

                Button {
                    coordinator.performNotchHaptic(.alignment)
                    mediaService.performCommand("next")
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.82))
                }
                .buttonStyle(NativeToolbarIconButtonStyle(size: 28))
                .accessibilityLabel("Next Track")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                )
        )
    }

    private func actionListRow(
        icon: String,
        title: String,
        shortcut: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            coordinator.performNotchHaptic(.alignment)
            action()
        } label: {
            NativeHoverListRow(icon: icon, title: title, shortcut: shortcut)
        }
        .buttonStyle(.plain)
    }
}

private struct NativeHoverListRow: View {
    let icon: String
    let title: String
    let shortcut: String
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 16)
            Text(title)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
            Spacer()
            Text(shortcut)
                .font(.system(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8.5)
        .background(hovered ? Color.white.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

private struct AnimatedNotchSpectrumBars: View {
    private func barHeight(index: Int, time: TimeInterval) -> CGFloat {
        let freq: Double = 4.6 + Double(index) * 0.9
        let phase: Double = Double(index) * 1.3
        let wave: Double = 0.5 + 0.5 * sin(time * freq + phase)
        return CGFloat(6.0 + 14.0 * wave)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<4, id: \.self) { idx in
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.88))
                        .frame(width: 3, height: barHeight(index: idx, time: t))
                }
            }
            .frame(height: 22, alignment: .bottom)
        }
    }
}

private struct LiveVoiceInlineWaveform: View {
    let level: Double
    let color: Color
    let active: Bool

    private func barHeight(index: Int, time: TimeInterval) -> CGFloat {
        guard active else { return 4 }
        let baseWave = 0.5 + 0.5 * sin(time * (4.8 + Double(index) * 0.85) + Double(index) * 1.1)
        let amp = max(0.18, min(1.0, level * 1.25))
        return CGFloat(4.0 + 11.0 * baseWave * amp)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<5, id: \.self) { idx in
                    Capsule(style: .continuous)
                        .fill(color)
                        .frame(width: 2.5, height: barHeight(index: idx, time: t))
                }
            }
            .frame(width: 24, height: 16)
        }
    }
}

// MARK: - Native macOS 26 Liquid Glass Backdrop (Non-Nested, Safe on macOS 26 & macOS 15 CI)

private struct NotchIslandShadowModifier: ViewModifier {
    let usesNativeLiquidGlass: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if usesNativeLiquidGlass {
            content
        } else {
            content.shadow(color: .black.opacity(0.32), radius: 24, x: 0, y: 14)
        }
    }
}

private struct LiquidGlassBackdropView<S: InsettableShape>: View {
    let style: NotchGlassStyle
    let tint: Color?
    let shape: S

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base: Glass = (style == .liquidClear) ? .clear : .regular
            let finalGlass: Glass = tint.map { base.tint($0) } ?? base
            Color.clear
                .glassEffect(finalGlass, in: shape)
        } else {
            fallbackBackdrop
        }
        #else
        fallbackBackdrop
        #endif
    }

    private var fallbackBackdrop: some View {
        ZStack {
            NotchGlassEffectView(
                material: style == .obsidian ? .hudWindow : .underWindowBackground,
                blendingMode: .behindWindow
            )
            if let tint {
                tint
            }
        }
        .clipShape(shape)
    }
}

// MARK: - Fallback Native Frosted macOS Behind-Window Glass View (macOS 15)

private struct NotchGlassEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

// MARK: - Quiet Native macOS Button Styles (Borderless Hover Wash — Zero AI-Template Glows)

private struct NativeToolbarIconButtonStyle: ButtonStyle {
    var size: CGFloat = 26
    var isActive: Bool = false
    var activeTint: Color = .accentColor

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, size: size, isActive: isActive, activeTint: activeTint)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let size: CGFloat
        let isActive: Bool
        let activeTint: Color
        @State private var hovered = false

        var body: some View {
            configuration.label
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(
                            isActive
                                ? activeTint.opacity(0.32)
                                : (hovered ? Color.white.opacity(0.12) : Color.clear)
                        )
                )
                .opacity(configuration.isPressed ? 0.72 : 1.0)
                .animation(.easeOut(duration: 0.12), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

private struct NativeSubtleTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration)
    }

    private struct BodyView: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.white.opacity(hovered ? 0.90 : 0.56))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovered ? Color.white.opacity(0.09) : Color.clear)
                )
                .opacity(configuration.isPressed ? 0.70 : 1.0)
                .animation(.easeOut(duration: 0.12), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

// MARK: - Animated Apple Messages Typing Indicator

private struct iOSTypingIndicatorBubble: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4.5) {
                ForEach(0..<3, id: \.self) { idx in
                    let wave = sin(t * 5.2 - Double(idx) * 0.75)
                    Circle()
                        .fill(Color.white.opacity(0.38 + 0.48 * max(0, wave)))
                        .frame(width: 6, height: 6)
                        .offset(y: CGFloat(-2.5 * max(0, wave)))
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: 16, bottomLeading: 5, bottomTrailing: 16, topTrailing: 16),
                    style: .continuous
                )
                .fill(Color.white.opacity(0.11))
            )
        }
    }
}
