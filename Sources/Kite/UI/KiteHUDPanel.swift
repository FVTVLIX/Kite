import SwiftUI
import AppKit

/// Native macOS 26 Liquid Glass Dynamic Island Conversation Window:
/// - True Apple Liquid Glass refraction (`.glassEffect` + `GlassEffectContainer` on macOS 26,
///   with luminous optical frosted fallback on macOS 15).
/// - Clean, bouncy Dynamic Island spring expand & tuck directly out of the physical MacBook notch.
/// - Rich on-notch controls: live Mode switcher, Pin Open toggle, Screen Area capture, and an inline
///   Liquid Glass Notch Studio drawer to customize glass material, tint, size, bounce feel, model, & toggles live!
public struct KiteHUDView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    @ObservedObject public var notchMetrics: NotchWindowMetrics
    public var onOpenSettings: () -> Void

    @State private var showCustomizeDrawer = false
    @State private var showActivityDrawer = false
    @State private var isHoveringHUD = false
    @FocusState private var isPromptFocused: Bool

    public init(
        coordinator: KiteCoordinator,
        notchMetrics: NotchWindowMetrics,
        onOpenSettings: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.notchMetrics = notchMetrics
        self.onOpenSettings = onOpenSettings
    }

    /// Adaptive conversation height factoring in notch size preset, messages, and inline studio/control drawers.
    public static func adaptiveChatHeight(
        messages: [KiteChatMessage],
        hasInlineControlCards: Bool,
        sizePreset: NotchSizePreset = .standard,
        showCustomizeDrawer: Bool = false
    ) -> CGFloat {
        let customizeExtra: CGFloat = showCustomizeDrawer ? 248 : 0
        if messages.isEmpty {
            let extraControls: CGFloat = hasInlineControlCards ? 56 : 0
            return min(sizePreset.maxChatHeight + 80, 276 + extraControls + customizeExtra)
        }
        let msgCount = messages.count
        let slideCount = messages.reduce(0) { $0 + $1.tourStops.count + $1.walkthroughSteps.count }
        let textChars = messages.reduce(0) { $0 + $1.text.count }
        let estimated = CGFloat(210 + msgCount * 48 + slideCount * 52 + min(140, textChars / 9))
        let extraControls: CGFloat = hasInlineControlCards ? 54 : 0
        return min(sizePreset.maxChatHeight + (showCustomizeDrawer ? 90 : 0), max(306, estimated + extraControls + customizeExtra))
    }

    private var adaptiveChatHeight: CGFloat {
        Self.adaptiveChatHeight(
            messages: coordinator.chatMessages,
            hasInlineControlCards: hasInlineControlCards,
            sizePreset: coordinator.settings.notchSize,
            showCustomizeDrawer: showCustomizeDrawer
        )
    }

    private var cardWidth: CGFloat {
        coordinator.settings.notchSize.cardWidth
    }

    private var isShown: Bool {
        notchMetrics.isPresented
    }

    private var islandAnimation: Animation {
        if !isShown {
            return .spring(response: 0.28, dampingFraction: 0.80, blendDuration: 0.06)
        }
        switch coordinator.settings.notchAnimationStyle {
        case .bouncy:
            return .spring(response: 0.44, dampingFraction: 0.64, blendDuration: 0.10)
        case .smooth:
            return .spring(response: 0.42, dampingFraction: 0.84, blendDuration: 0.10)
        case .snappy:
            return .spring(response: 0.30, dampingFraction: 0.72, blendDuration: 0.06)
        }
    }

    private var accentColor: Color {
        switch coordinator.settings.notchTint {
        case .adaptive: return GoogleGeminiPalette.blue
        case .blue: return Color(red: 0.18, green: 0.54, blue: 1.0)
        case .purple: return Color(red: 0.60, green: 0.38, blue: 1.0)
        case .green: return Color(red: 0.18, green: 0.78, blue: 0.50)
        case .rose: return Color(red: 0.98, green: 0.32, blue: 0.52)
        case .amber: return Color(red: 0.98, green: 0.66, blue: 0.16)
        }
    }

    private var glassTintColor: Color? {
        switch coordinator.settings.notchGlassStyle {
        case .liquidClear:
            return coordinator.settings.notchTint == .adaptive ? nil : accentColor.opacity(0.10)
        case .liquidGlass:
            return coordinator.settings.notchTint == .adaptive
                ? Color(red: 0.08, green: 0.09, blue: 0.14).opacity(0.18)
                : accentColor.opacity(0.16)
        case .obsidian:
            return coordinator.settings.notchTint == .adaptive
                ? Color(red: 0.03, green: 0.04, blue: 0.07).opacity(0.56)
                : accentColor.opacity(0.24)
        case .aurora:
            return accentColor.opacity(0.22)
        }
    }

    public var body: some View {
        let topInset = notchMetrics.hasPhysicalNotch ? notchMetrics.notchHeight : 0

        VStack(spacing: 0) {
            liquidGlassIsland(topNotchInset: topInset)
                .scaleEffect(
                    x: isShown ? 1.0 : 0.42,
                    y: isShown ? 1.0 : 0.14,
                    anchor: .top
                )
                .offset(y: isShown ? 0 : -12)
                .opacity(isShown ? 1.0 : 0.0)
                .blur(radius: isShown ? 0 : 3.0)
                .animation(islandAnimation, value: isShown)
                .onHover { hovering in
                    isHoveringHUD = hovering
                    coordinator.setHUDHovered(hovering)
                }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: adaptiveChatHeight)
        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: cardWidth)
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: showCustomizeDrawer)
        .animation(.spring(response: 0.24, dampingFraction: 0.80), value: hasPromptText)
        .animation(.spring(response: 0.30, dampingFraction: 0.82), value: coordinator.chatMessages.count)
        .animation(.easeOut(duration: 0.18), value: coordinator.pendingConfirmation != nil)
        .animation(.easeOut(duration: 0.18), value: coordinator.isAutomationRunning)
        .animation(.easeOut(duration: 0.18), value: coordinator.isGuidedTourActive)
        .animation(.easeOut(duration: 0.18), value: coordinator.activeWalkthroughSteps.count)
        .onAppear {
            if coordinator.notchPresentation == .expanded {
                isPromptFocused = true
                coordinator.noteHUDInteraction()
            }
        }
        .onChange(of: coordinator.notchPresentation) { _, newValue in
            if newValue == .expanded {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    isPromptFocused = true
                }
            } else if newValue == .hidden {
                isPromptFocused = false
                showCustomizeDrawer = false
            }
        }
        .onChange(of: isBusy) { wasBusy, nowBusy in
            if wasBusy && !nowBusy && coordinator.notchPresentation == .expanded {
                isPromptFocused = true
            }
        }
    }

    // MARK: - Main Liquid Glass Dynamic Island Shell

    private func liquidGlassIsland(topNotchInset: CGFloat) -> some View {
        let isMergedNotch = topNotchInset > 0
        let windowShape = UnevenRoundedRectangle(
            cornerRadii: .init(
                topLeading: isMergedNotch ? 0 : 28,
                bottomLeading: 30,
                bottomTrailing: 30,
                topTrailing: isMergedNotch ? 0 : 28
            ),
            style: .continuous
        )

        return VStack(spacing: 0) {
                // Seamless sculpted top bridge behind the physical MacBook notch
                if topNotchInset > 0 {
                    Color.clear.frame(height: topNotchInset)
                }

                // A. Interactive Liquid Glass Control Header
                liquidHeaderBar
                    .opacity(isShown ? 1.0 : 0.0)
                    .offset(y: isShown ? 0 : -4)
                    .animation(.easeOut(duration: 0.22).delay(isShown ? 0.04 : 0), value: isShown)

                // B. Collapsible On-Notch Live Customization Studio Drawer
                if showCustomizeDrawer {
                    notchCustomizeDrawer
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                        .transition(
                            .asymmetric(
                                insertion: .scale(scale: 0.94, anchor: .top).combined(with: .opacity),
                                removal: .scale(scale: 0.96, anchor: .top).combined(with: .opacity)
                            )
                        )
                }

                // C. Scrollable Conversation Feed (or Luminous Liquid Glass Empty Hero)
                Group {
                    if coordinator.chatMessages.isEmpty && !shouldShowTypingIndicator {
                        emptyLiquidHeroArea
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView(.vertical, showsIndicators: false) {
                                LazyVStack(alignment: .leading, spacing: 12) {
                                    ForEach(Array(coordinator.chatMessages.enumerated()), id: \.element.id) { idx, msg in
                                        let isLatestAssistant = msg.role == .assistant && idx == coordinator.chatMessages.count - 1
                                        iOSChatBubbleRow(msg, isLatestAssistant: isLatestAssistant)
                                            .id(msg.id)
                                            .transition(
                                                .asymmetric(
                                                    insertion: .scale(scale: 0.92, anchor: msg.role == .user ? .bottomTrailing : .bottomLeading)
                                                        .combined(with: .opacity),
                                                    removal: .opacity
                                                )
                                            )
                                    }

                                    if shouldShowTypingIndicator {
                                        iOSTypingIndicatorBubble()
                                            .id("kite-typing-indicator")
                                            .transition(.scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity))
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.top, 8)
                                .padding(.bottom, 14)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .mask(
                                VStack(spacing: 0) {
                                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                        .frame(height: 10)
                                    Color.black
                                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                        .frame(height: 12)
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
                }
                .opacity(isShown ? 1.0 : 0.0)
                .offset(y: isShown ? 0 : 6)
                .animation(.spring(response: 0.36, dampingFraction: 0.82).delay(isShown ? 0.05 : 0), value: isShown)

                // D. Inline Active Task Controls (Tour, Automation, Walkthrough, Safety, Error)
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
                    .padding(.bottom, 8)
                }

                // E. Floating Liquid Glass Composer Dock
                liquidGlassComposerDock
                    .opacity(isShown ? 1.0 : 0.0)
                    .offset(y: isShown ? 0 : 8)
                    .animation(.spring(response: 0.38, dampingFraction: 0.78).delay(isShown ? 0.06 : 0), value: isShown)
            }
            .frame(width: cardWidth, height: adaptiveChatHeight + topNotchInset)
            .background(
                ZStack {
                    LiquidGlassBackdropView(
                        style: coordinator.settings.notchGlassStyle,
                        tint: glassTintColor,
                        shape: windowShape
                    )
                    liquidOpticalUnderlay(shape: windowShape, isMergedNotch: isMergedNotch, topNotchInset: topNotchInset)
                }
            )
            .overlay(
                liquidSpecularRimOverlay(shape: windowShape)
            )
            .clipShape(windowShape)
            .shadow(color: .black.opacity(0.32), radius: 26, x: 0, y: 16)
            .shadow(color: accentColor.opacity(isActivelyEngaged ? 0.28 : 0.10), radius: 22, x: 0, y: 6)
            .padding(.top, isMergedNotch ? 0 : 4)
    }

    // MARK: - Optical Liquid Glass Underlay & Specular Refraction Rim

    private func liquidOpticalUnderlay(
        shape: UnevenRoundedRectangle,
        isMergedNotch: Bool,
        topNotchInset: CGFloat
    ) -> some View {
        ZStack(alignment: .top) {
            // Subtle optical aurora prism sheen when Aurora style or actively thinking
            if coordinator.settings.notchGlassStyle == .aurora || isActivelyEngaged {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isShown)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let dx = 0.5 + 0.22 * sin(t * 0.55)
                    let dy = 0.16 + 0.08 * cos(t * 0.42)
                    ZStack {
                        RadialGradient(
                            colors: [
                                accentColor.opacity(coordinator.settings.notchGlassStyle == .aurora ? 0.26 : 0.16),
                                GoogleGeminiPalette.green.opacity(0.08),
                                Color.clear
                            ],
                            center: UnitPoint(x: dx, y: dy),
                            startRadius: 8,
                            endRadius: cardWidth * 0.62
                        )
                        RadialGradient(
                            colors: [
                                Color(red: 0.62, green: 0.34, blue: 0.98).opacity(coordinator.settings.notchGlassStyle == .aurora ? 0.16 : 0.07),
                                Color.clear
                            ],
                            center: UnitPoint(x: 1.0 - dx, y: 0.78),
                            startRadius: 6,
                            endRadius: cardWidth * 0.55
                        )
                    }
                }
            } else if coordinator.settings.notchGlassStyle == .obsidian {
                // Deep obsidian smoked tint without killing behind-window refraction
                LinearGradient(
                    colors: [
                        Color(red: 0.03, green: 0.04, blue: 0.07).opacity(0.46),
                        Color(red: 0.05, green: 0.06, blue: 0.10).opacity(0.36)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else if coordinator.settings.notchGlassStyle == .liquidGlass {
                // Whisper-light contrast scrim so white text remains razor-sharp over bright apps while staying genuinely glassy
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.24),
                        Color.black.opacity(0.14),
                        Color.black.opacity(0.22)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                // Liquid Clear: ultra-clean minimal radial legibility whisper
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.14),
                        Color.black.opacity(0.07),
                        Color.black.opacity(0.15)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            // Sculpted matte-black camera housing bridge so the island flows organically out of the MacBook notch
            if isMergedNotch && topNotchInset > 0 {
                LinearGradient(
                    colors: [Color.black.opacity(0.95), Color.black.opacity(0.55), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: topNotchInset + 12)
            }
        }
        .clipShape(shape)
    }

    private func liquidSpecularRimOverlay(shape: UnevenRoundedRectangle) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isShown || (!isActivelyEngaged && coordinator.settings.notchGlassStyle != .aurora))) { timeline in
            let angle = (timeline.date.timeIntervalSinceReferenceDate * 24.0).truncatingRemainder(dividingBy: 360)
            let flow = GoogleGeminiPalette.angularGradient(angleDegrees: angle)
            ZStack {
                // Crisp liquid-glass refractive edge highlight (bright top-left specular catchlight)
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.42), location: 0.00),
                            .init(color: Color.white.opacity(0.14), location: 0.28),
                            .init(color: Color.white.opacity(0.06), location: 0.65),
                            .init(color: Color.white.opacity(0.24), location: 1.00)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )

                // Luminous 4-color Gemini refraction ribbon during Aurora mode or active thinking/listening
                if isActivelyEngaged || coordinator.settings.notchGlassStyle == .aurora {
                    shape.strokeBorder(flow, lineWidth: isActivelyEngaged ? 1.5 : 1.0)
                        .opacity(isActivelyEngaged ? 0.85 : 0.40)
                }
            }
        }
    }

    // MARK: - A. Interactive Liquid Glass Header Bar

    private var liquidHeaderBar: some View {
        HStack(spacing: 8) {
            // Interactive Mode Switcher Glass Pill right on the notch!
            Menu {
                ForEach(KiteMode.allCases) { item in
                    Button {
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
                HStack(spacing: 6) {
                    AnimatedGeminiSparkle(
                        state: coordinator.state,
                        audioLevel: max(coordinator.inputAudioLevel, coordinator.outputAudioLevel),
                        size: 15
                    )
                    .frame(width: 17, height: 17)

                    Text(coordinator.mode.rawValue)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.60))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .contentShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .modifier(LiquidGlassPillModifier(tint: accentColor.opacity(0.14), interactive: true))
            .help("Switch Kite Mode")

            // Live Context / Status Pill
            HStack(spacing: 5) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6, height: 6)
                    .shadow(color: statusDotColor.opacity(0.8), radius: 3)
                Text(chatHeaderSubtitle)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .modifier(LiquidGlassPillModifier(tint: nil, interactive: false))

            Spacer(minLength: 4)

            // On-Notch Quick Action Glass Orbs
            HStack(spacing: 5) {
                // Select Screen Region right from the notch
                Button {
                    coordinator.beginRegionSelect()
                } label: {
                    Image(systemName: coordinator.selectedRegion != nil ? "viewfinder.circle.fill" : "viewfinder")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(coordinator.selectedRegion != nil ? accentColor : .white.opacity(0.86))
                }
                .buttonStyle(LiquidGlassOrbButtonStyle(
                    tint: coordinator.selectedRegion != nil ? accentColor.opacity(0.24) : nil
                ))
                .help("Select Screen Area (⌥S)")

                // Pin / Keep Open Toggle right on the notch
                Button {
                    coordinator.toggleNotchPinned()
                } label: {
                    Image(systemName: coordinator.isNotchPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(coordinator.isNotchPinned ? .white : .white.opacity(0.82))
                        .rotationEffect(.degrees(coordinator.isNotchPinned ? 0 : 35))
                }
                .buttonStyle(LiquidGlassOrbButtonStyle(
                    tint: coordinator.isNotchPinned ? accentColor.opacity(0.45) : nil
                ))
                .help(coordinator.isNotchPinned ? "Unpin Notch" : "Pin Notch Open")

                // Live Notch Customization Studio Toggle
                Button {
                    coordinator.noteHUDInteraction()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) {
                        showCustomizeDrawer.toggle()
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(showCustomizeDrawer ? .white : .white.opacity(0.84))
                }
                .buttonStyle(LiquidGlassOrbButtonStyle(
                    tint: showCustomizeDrawer ? accentColor.opacity(0.45) : nil
                ))
                .help("Customize Notch Glass & Options")

                if !coordinator.chatMessages.isEmpty {
                    Button {
                        coordinator.noteHUDInteraction()
                        coordinator.startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.84))
                    }
                    .buttonStyle(LiquidGlassOrbButtonStyle())
                    .help("New Chat")
                }

                Button {
                    coordinator.isNotchPinned = false
                    coordinator.dismiss()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.82))
                }
                .buttonStyle(LiquidGlassOrbButtonStyle())
                .help("Tuck into Notch (Esc / ⌥Space)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 11)
        .padding(.bottom, 8)
    }

    // MARK: - B. Inline On-Notch Liquid Glass Customization Studio Drawer

    private var notchCustomizeDrawer: some View {
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(alignment: .leading, spacing: 11) {
            // Row 1: Glass Material Selector
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("GLASS MATERIAL")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.54))
                        .tracking(0.6)
                    Spacer()
                    // Tint color swatches right alongside material header
                    HStack(spacing: 6) {
                        ForEach(NotchTintPreset.allCases) { preset in
                            let selected = coordinator.settings.notchTint == preset
                            Button {
                                coordinator.noteHUDInteraction()
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                    coordinator.settings.notchTint = preset
                                }
                            } label: {
                                Circle()
                                    .fill(tintSwatchColor(preset))
                                    .frame(width: 14, height: 14)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.white, lineWidth: selected ? 1.8 : 0.6)
                                            .opacity(selected ? 1.0 : 0.35)
                                    )
                                    .scaleEffect(selected ? 1.18 : 1.0)
                            }
                            .buttonStyle(.plain)
                            .help("Tint: \(preset.rawValue)")
                        }
                    }
                }

                HStack(spacing: 6) {
                    ForEach(NotchGlassStyle.allCases) { style in
                        let selected = coordinator.settings.notchGlassStyle == style
                        Button {
                            coordinator.noteHUDInteraction()
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                                coordinator.settings.notchGlassStyle = style
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: style.systemImage)
                                    .font(.system(size: 10, weight: .semibold))
                                Text(style.shortLabel)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                            }
                            .foregroundStyle(selected ? .white : .white.opacity(0.74))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? accentColor.opacity(0.50) : Color.white.opacity(0.08))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(selected ? 0.40 : 0.12), lineWidth: 0.75)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Row 2: Size + Bounce Physics
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("NOTCH SIZE")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.54))
                        .tracking(0.6)
                    HStack(spacing: 4) {
                        ForEach(NotchSizePreset.allCases) { size in
                            let selected = coordinator.settings.notchSize == size
                            Button {
                                coordinator.noteHUDInteraction()
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.74)) {
                                    coordinator.settings.notchSize = size
                                }
                            } label: {
                                Text(size.rawValue)
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(selected ? .white : .white.opacity(0.72))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(selected ? accentColor.opacity(0.46) : Color.white.opacity(0.08))
                                            .overlay(
                                                Capsule(style: .continuous)
                                                    .strokeBorder(Color.white.opacity(selected ? 0.36 : 0.10), lineWidth: 0.7)
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("SPRING FEEL")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.54))
                        .tracking(0.6)
                    HStack(spacing: 4) {
                        ForEach(NotchAnimationStyle.allCases) { anim in
                            let selected = coordinator.settings.notchAnimationStyle == anim
                            Button {
                                coordinator.noteHUDInteraction()
                                coordinator.settings.notchAnimationStyle = anim
                            } label: {
                                Text(anim.rawValue)
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(selected ? .white : .white.opacity(0.72))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(selected ? accentColor.opacity(0.46) : Color.white.opacity(0.08))
                                            .overlay(
                                                Capsule(style: .continuous)
                                                    .strokeBorder(Color.white.opacity(selected ? 0.36 : 0.10), lineWidth: 0.7)
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Row 3: Quick Model Picker + Feature Toggles
            HStack(spacing: 6) {
                Menu {
                    ForEach(AppSettings.suggestedActionModels, id: \.self) { model in
                        Button {
                            coordinator.noteHUDInteraction()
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
                        Image(systemName: "cpu")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accentColor)
                        Text(shortModelLabel(coordinator.settings.actionModel))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.09))
                            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7))
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                quickOptionTogglePill(
                    title: "Bubble",
                    icon: "bubble.left.fill",
                    isOn: $coordinator.settings.showCursorSpeechBubble
                )

                quickOptionTogglePill(
                    title: "Voice",
                    icon: "speaker.wave.2.fill",
                    isOn: $coordinator.settings.speakResponsesAloud
                )

                Spacer(minLength: 2)

                Button {
                    showCustomizeDrawer = false
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(Color.white.opacity(0.09))
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7))
                        )
                }
                .buttonStyle(.plain)
                .help("Open Full Settings…")
            }

            // Row 4: Auto-Hide Delay Picker
            HStack(spacing: 6) {
                Text("AUTO-HIDE")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.54))
                    .tracking(0.6)
                Spacer()
                ForEach([(0.0, "Off"), (8.0, "8s"), (15.0, "15s"), (30.0, "30s")], id: \.0) { seconds, label in
                    let isSelected = abs(coordinator.settings.hudAutoHideSeconds - seconds) < 1.0
                    Button {
                        coordinator.noteHUDInteraction()
                        coordinator.settings.hudAutoHideSeconds = seconds
                    } label: {
                        Text(label)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.68))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isSelected ? accentColor.opacity(0.45) : Color.white.opacity(0.07))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(isSelected ? 0.34 : 0.10), lineWidth: 0.7)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(
            cardShape
                .fill(Color.black.opacity(0.24))
                .overlay(
                    cardShape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.24), Color.white.opacity(0.07)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
                )
        )
    }

    private func quickOptionTogglePill(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Button {
            coordinator.noteHUDInteraction()
            withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(isOn.wrappedValue ? .white : .white.opacity(0.62))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(isOn.wrappedValue ? accentColor.opacity(0.42) : Color.white.opacity(0.07))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(isOn.wrappedValue ? 0.36 : 0.10), lineWidth: 0.7)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func tintSwatchColor(_ preset: NotchTintPreset) -> Color {
        switch preset {
        case .adaptive: return Color.white.opacity(0.85)
        case .blue: return Color(red: 0.22, green: 0.58, blue: 1.0)
        case .purple: return Color(red: 0.65, green: 0.44, blue: 1.0)
        case .green: return Color(red: 0.22, green: 0.82, blue: 0.54)
        case .rose: return Color(red: 1.0, green: 0.36, blue: 0.56)
        case .amber: return Color(red: 1.0, green: 0.70, blue: 0.20)
        }
    }

    private func shortModelLabel(_ model: String) -> String {
        model
            .replacingOccurrences(of: "gemini-", with: "")
            .replacingOccurrences(of: "-preview-10-2025", with: "")
    }

    // MARK: - C. Luminous Liquid Glass Empty Hero

    private var emptyLiquidHeroArea: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 8)

            ZStack {
                // Soft ambient refraction bloom behind the glass prism orb
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                accentColor.opacity(0.36),
                                GoogleGeminiPalette.green.opacity(0.14),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 2,
                            endRadius: 42
                        )
                    )
                    .frame(width: 82, height: 82)

                // Tactile floating Liquid Glass emblem orb
                AnimatedGeminiSparkle(state: coordinator.state, audioLevel: 0, size: 24)
                    .frame(width: 48, height: 48)
                    .modifier(LiquidGlassCircleModifier(tint: accentColor.opacity(0.12), interactive: false))
            }

            VStack(spacing: 4) {
                Text(
                    coordinator.activeTargetAppName.isEmpty
                        ? "How can I help?"
                        : "Ready in \(coordinator.activeTargetAppName)"
                )
                .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
                .lineLimit(1)

                Text("Ask about your screen, run workflows, or press ⌥D to dictate")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 22)
    }

    // MARK: - E. Floating Liquid Glass Composer Dock

    private var liquidGlassComposerDock: some View {
        HStack(spacing: 8) {
            toolsMenuButton(icon: "plus")

            HStack(spacing: 6) {
                TextField("Message Kite…", text: $coordinator.promptText)
                    .textFieldStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(.white)
                    .focused($isPromptFocused)
                    .onSubmit { coordinator.submitPrompt() }
                    .onChange(of: coordinator.promptText) { _, _ in
                        coordinator.noteHUDInteraction()
                    }

                if coordinator.selectedRegion != nil {
                    selectedRegionBadge
                }

                micButton
            }
            .padding(.leading, 14)
            .padding(.trailing, 5)
            .padding(.vertical, 5.5)
            .modifier(
                LiquidGlassPillModifier(
                    tint: isPromptFocused ? accentColor.opacity(0.16) : Color.black.opacity(0.12),
                    interactive: true
                )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isPromptFocused ? accentColor.opacity(0.65) : Color.white.opacity(0.20),
                        lineWidth: isPromptFocused ? 1.1 : 0.7
                    )
            )
            .animation(.easeOut(duration: 0.18), value: isPromptFocused)

            sendOrStopButton
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 13)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        if shouldShowTypingIndicator {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                proxy.scrollTo("kite-typing-indicator", anchor: .bottom)
            }
        } else if let lastID = coordinator.chatMessages.last?.id {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                proxy.scrollTo(lastID, anchor: .bottom)
            }
        }
    }

    // MARK: - Liquid Glass iOS Message Bubbles

    @ViewBuilder
    private func iOSChatBubbleRow(_ msg: KiteChatMessage, isLatestAssistant: Bool) -> some View {
        if msg.role == .user {
            userChatBubble(msg.text)
        } else {
            assistantChatBubble(msg, isLatestAssistant: isLatestAssistant)
        }
    }

    private func userChatBubble(_ text: String) -> some View {
        let shape = UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: 20, bottomLeading: 20, bottomTrailing: 6, topTrailing: 20),
            style: .continuous
        )
        return HStack {
            Spacer(minLength: 64)
            Text(text)
                .font(.system(size: 13.2, weight: .regular))
                .foregroundStyle(.white)
                .lineSpacing(2.2)
                .padding(.horizontal, 14)
                .padding(.vertical, 9.5)
                .background(
                    shape.fill(
                        LinearGradient(
                            colors: [
                                accentColor.opacity(0.95),
                                accentColor.opacity(0.76)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.38), Color.white.opacity(0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.85
                    )
                )
                .shadow(color: accentColor.opacity(0.30), radius: 10, x: 0, y: 4)
                .textSelection(.enabled)
        }
    }

    private func assistantChatBubble(_ msg: KiteChatMessage, isLatestAssistant: Bool) -> some View {
        let bubbleShape = UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: 20, bottomLeading: 6, bottomTrailing: 20, topTrailing: 20),
            style: .continuous
        )
        return HStack(alignment: .bottom, spacing: 8) {
            GeminiSparkleShape(innerRatio: 0.50)
                .fill(GoogleGeminiPalette.angularGradient(angleDegrees: -35))
                .frame(width: 11.5, height: 11.5)
                .frame(width: 24, height: 24)
                .modifier(LiquidGlassCircleModifier(tint: nil, interactive: false))
                .padding(.bottom, isLatestAssistant && !msg.text.isEmpty ? 26 : 2)

            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 9) {
                    if !msg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(msg.text)
                            .font(.system(size: 13.2, weight: .regular))
                            .foregroundStyle(.white.opacity(0.97))
                            .shadow(color: .black.opacity(0.18), radius: 1.5, y: 0.5)
                            .lineSpacing(2.4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }

                    if let rect = msg.highlightRect, msg.tourStops.isEmpty, msg.walkthroughSteps.isEmpty {
                        Button {
                            coordinator.noteHUDInteraction()
                            coordinator.focusHighlight(rect: rect, label: msg.highlightLabel)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "scope")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(msg.highlightLabel ?? "Show on Screen")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .modifier(LiquidGlassPillModifier(tint: accentColor.opacity(0.30), interactive: true))
                        }
                        .buttonStyle(.plain)
                    }

                    if !msg.tourStops.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(msg.tourStops.enumerated()), id: \.element.id) { idx, stop in
                                tourSlideRow(stop, index: idx)
                            }
                        }
                    }

                    if !msg.walkthroughSteps.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(msg.walkthroughSteps.enumerated()), id: \.element.id) { idx, step in
                                walkthroughStepRow(step, index: idx, allSteps: msg.walkthroughSteps)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10.5)
                .background(
                    bubbleShape.fill(Color.black.opacity(0.22))
                )
                .overlay(
                    bubbleShape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.26), Color.white.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
                )

                if isLatestAssistant && !msg.text.isEmpty {
                    latestAssistantQuickActions(msg.text)
                }
            }
            Spacer(minLength: 20)
        }
    }

    private func tourSlideRow(_ stop: GuidedTourStop, index: Int) -> some View {
        let isActive = coordinator.activeHighlightedSlideID == stop.id
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            coordinator.noteHUDInteraction()
            coordinator.focusTourStop(stop)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 19, height: 19)
                    .background(Circle().fill(isActive ? accentColor : Color.white.opacity(0.18)))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(stop.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(stop.callout)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: isActive ? "sparkles" : "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isActive ? accentColor : .white.opacity(0.55))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                cardShape
                    .fill(isActive ? accentColor.opacity(0.24) : Color.black.opacity(0.22))
                    .overlay(cardShape.strokeBorder(isActive ? accentColor.opacity(0.70) : Color.white.opacity(0.12), lineWidth: 0.8))
            )
        }
        .buttonStyle(.plain)
    }

    private func walkthroughStepRow(_ step: WalkthroughStep, index: Int, allSteps: [WalkthroughStep]) -> some View {
        let isActive = !coordinator.activeWalkthroughSteps.isEmpty && coordinator.currentWalkthroughIndex == index
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            coordinator.noteHUDInteraction()
            coordinator.focusWalkthroughStep(at: index, in: allSteps)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text("\(step.stepNumber)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 19, height: 19)
                    .background(Circle().fill(isActive ? GoogleGeminiPalette.green : Color.white.opacity(0.18)))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(step.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isActive ? GoogleGeminiPalette.green : .white.opacity(0.55))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                cardShape
                    .fill(isActive ? GoogleGeminiPalette.green.opacity(0.20) : Color.black.opacity(0.22))
                    .overlay(cardShape.strokeBorder(isActive ? GoogleGeminiPalette.green.opacity(0.65) : Color.white.opacity(0.12), lineWidth: 0.8))
            )
        }
        .buttonStyle(.plain)
    }

    private func latestAssistantQuickActions(_ text: String) -> some View {
        HStack(spacing: 6) {
            if !coordinator.activeTargetAppName.isEmpty {
                Button {
                    coordinator.insertLastResponseIntoActiveApp()
                } label: {
                    Label("Insert", systemImage: "text.insert")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.88))
                }
                .buttonStyle(LiquidGlassPillActionButtonStyle())
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.84))
            }
            .buttonStyle(LiquidGlassPillActionButtonStyle())

            Button {
                coordinator.toggleSpeakCurrentResponse()
            } label: {
                Image(systemName: coordinator.isSpeakingReply ? "speaker.wave.3.fill" : "speaker.wave.2")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(coordinator.isSpeakingReply ? accentColor : .white.opacity(0.82))
            }
            .buttonStyle(LiquidGlassPillActionButtonStyle())
            .help("Read aloud")
        }
        .padding(.leading, 2)
    }

    // MARK: - Shared Controls

    private var selectedRegionBadge: some View {
        Button {
            coordinator.clearAnnotations()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 10))
                Text("Area")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(accentColor.opacity(0.45)))
        }
        .buttonStyle(.plain)
        .help("Click to clear selected region")
    }

    private var micButton: some View {
        let micActive = coordinator.mode == .liveVoice ? coordinator.isLiveSessionActive : coordinator.isDictating
        return Button {
            coordinator.noteHUDInteraction()
            if coordinator.mode == .liveVoice {
                coordinator.toggleLiveSession()
            } else {
                coordinator.toggleDictation()
            }
        } label: {
            Image(systemName: micActive ? "mic.fill" : "mic")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(micActive ? .white : .white.opacity(0.82))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(
                        micActive
                            ? (coordinator.isDictating ? GoogleGeminiPalette.red : accentColor)
                            : Color.white.opacity(0.08)
                    )
                )
        }
        .buttonStyle(.plain)
        .scaleEffect(micActive ? 1.08 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.65), value: micActive)
        .help(coordinator.mode == .liveVoice ? "Toggle Live Voice" : "Dictate (⌥D)")
    }

    private func toolsMenuButton(icon: String) -> some View {
        Menu {
            if !coordinator.memoryStore.workflows.isEmpty {
                Section("Workflows") {
                    ForEach(coordinator.memoryStore.workflows) { wf in
                        Button {
                            coordinator.noteHUDInteraction()
                            coordinator.runWorkflow(wf)
                        } label: {
                            Label("\(wf.name) (/\(wf.trigger))", systemImage: "bolt.fill")
                        }
                    }
                }
                Divider()
            }
            Button {
                coordinator.beginRegionSelect()
            } label: {
                Label("Select Screen Area (⌥S)", systemImage: "viewfinder")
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
                    Label("Clear Bubble & Highlight (Esc)", systemImage: "eraser")
                }
            }
            Button {
                coordinator.noteHUDInteraction()
                withAnimation(.spring(response: 0.26, dampingFraction: 0.80)) {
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
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.90))
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 34, height: 34)
        .modifier(LiquidGlassCircleModifier(tint: nil, interactive: true))
        .help("Workflows & Tools")
    }

    @ViewBuilder
    private var sendOrStopButton: some View {
        if isBusy {
            Button {
                coordinator.emergencyStop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .modifier(LiquidGlassCircleModifier(tint: GoogleGeminiPalette.red.opacity(0.75), interactive: true))
            .help("Stop (⌥Esc)")
        } else {
            Button {
                coordinator.submitPrompt()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(hasPromptText ? .white : .white.opacity(0.45))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .modifier(
                LiquidGlassCircleModifier(
                    tint: hasPromptText ? accentColor.opacity(0.82) : nil,
                    interactive: true
                )
            )
            .scaleEffect(hasPromptText ? 1.05 : 0.96)
            .animation(.spring(response: 0.25, dampingFraction: 0.62), value: hasPromptText)
            .disabled(!hasPromptText)
        }
    }

    // MARK: - Inline Sub-Cards

    private func errorBanner(_ msg: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(GoogleGeminiPalette.red)
                .font(.system(size: 12))
            Text(msg)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer()
            Button {
                coordinator.state = .summoned
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(GoogleGeminiPalette.red.opacity(0.24))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(GoogleGeminiPalette.red.opacity(0.55), lineWidth: 0.85)
                )
        )
    }

    private var automationControlCard: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(coordinator.isAutomationPaused ? GoogleGeminiPalette.yellow : GoogleGeminiPalette.green)
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 1) {
                Text(
                    coordinator.isAutomationPaused
                        ? "Paused · Step \(max(1, coordinator.activeAutomationStep))/\(coordinator.settings.maxAgentSteps)"
                        : "Step \(max(1, coordinator.activeAutomationStep))/\(coordinator.settings.maxAgentSteps)"
                )
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)

                if !coordinator.automationStepSummary.isEmpty {
                    Text(coordinator.automationStepSummary)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }
            }

            Spacer()

            if coordinator.isAutomationPaused {
                Button {
                    coordinator.stepAutomationOnce()
                } label: {
                    Label("Step", systemImage: "forward.frame.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)

                Button {
                    coordinator.resumeAutomation()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(accentColor))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    coordinator.pauseAutomation()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }

            Button {
                coordinator.emergencyStop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(GoogleGeminiPalette.red))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.black.opacity(0.24))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder((coordinator.isAutomationPaused ? GoogleGeminiPalette.yellow : accentColor).opacity(0.50), lineWidth: 0.85)
                )
        )
    }

    private var guidedTourControlCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accentColor)

            Text("Spot \(coordinator.guidedTourIndex + 1)/\(max(1, coordinator.guidedTourTotal))")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(accentColor.opacity(0.35)))

            Text(coordinator.guidedTourCurrentTitle)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(1)

            Spacer()

            Button {
                coordinator.skipToNextTourStop()
            } label: {
                Label("Next", systemImage: "forward.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(accentColor))
            }
            .buttonStyle(.plain)

            Button {
                coordinator.stopGuidedTour(returnToCursor: true)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 21, height: 21)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.black.opacity(0.24))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(GoogleGeminiPalette.strokeGradient.opacity(0.50), lineWidth: 0.85)
                )
        )
    }

    private var walkthroughNavigatorCard: some View {
        let total = coordinator.activeWalkthroughSteps.count
        let idx = min(max(coordinator.currentWalkthroughIndex, 0), max(0, total - 1))
        let step = coordinator.activeWalkthroughSteps[idx]

        return HStack(spacing: 8) {
            Text("STEP \(step.stepNumber)/\(total)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(GoogleGeminiPalette.green)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(GoogleGeminiPalette.green.opacity(0.20)))

            Text(step.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer()

            Button {
                coordinator.previousWalkthroughStep()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(idx > 0 ? .white : .white.opacity(0.3))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .disabled(idx == 0)

            Button {
                coordinator.nextWalkthroughStep()
            } label: {
                Text(idx + 1 < total ? "Next" : "Done")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(idx + 1 < total ? accentColor : GoogleGeminiPalette.green))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.black.opacity(0.24))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(GoogleGeminiPalette.green.opacity(0.50), lineWidth: 0.85)
                )
        )
    }

    private var activityDrawerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Activity")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                Spacer()
                Button {
                    showActivityDrawer = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.60))
                }
                .buttonStyle(.plain)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(coordinator.activityLog.suffix(15)) { entry in
                        HStack(alignment: .top, spacing: 6) {
                            Text(entry.role.rawValue.uppercased())
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(roleColor(entry.role))
                                .frame(width: 44, alignment: .leading)
                            Text(entry.text)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.90))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .frame(maxHeight: 110)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.black.opacity(0.32))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                )
        )
    }

    private func safetyConfirmationCard(_ confirmation: ActionConfirmation) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 16))
                .foregroundStyle(GoogleGeminiPalette.yellow)

            VStack(alignment: .leading, spacing: 1) {
                Text("Approve Action?")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text("\(confirmation.summary) — \(confirmation.reason)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.84))
                    .lineLimit(2)
            }

            Spacer()

            Button("Deny") {
                coordinator.resolveConfirmation(approved: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(GoogleGeminiPalette.red)

            Button("Allow") {
                coordinator.resolveConfirmation(approved: true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(accentColor)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color(red: 0.20, green: 0.15, blue: 0.08).opacity(0.85))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(GoogleGeminiPalette.yellow.opacity(0.60), lineWidth: 0.9)
                )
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

    private var statusDotColor: Color {
        if coordinator.isDictating { return GoogleGeminiPalette.red }
        if isBusy { return accentColor }
        if coordinator.isGuidedTourActive || !coordinator.activeWalkthroughSteps.isEmpty {
            return GoogleGeminiPalette.yellow
        }
        return GoogleGeminiPalette.green
    }

    private var chatHeaderSubtitle: String {
        if coordinator.isGuidedTourActive {
            return "Spot \(coordinator.guidedTourIndex + 1)/\(max(1, coordinator.guidedTourTotal))"
        }
        if coordinator.isDictating {
            return "Listening…"
        }
        if isBusy {
            return coordinator.state.statusLabel
        }
        if !coordinator.activeTargetAppName.isEmpty {
            return coordinator.activeTargetAppName
        }
        return "Ready"
    }

    private var hasPromptText: Bool {
        !coordinator.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

// MARK: - Native macOS 26 Liquid Glass Backdrop (Non-Nested, Safe on Both macOS 26 & macOS 15 CI)

/// Renders true Apple macOS 26 Liquid Glass strictly as a non-nested background layer
/// so inner controls, ScrollView, and TextField render with 100% crispness and zero glass-nesting suppression.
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

/// Inner specular liquid-glass pill layered cleanly above the island's native Liquid Glass backdrop
/// (avoids illegal nested `.glassEffect` calls while preserving crisp refractive catchlights).
private struct LiquidGlassPillModifier: ViewModifier {
    let tint: Color?
    let interactive: Bool

    func body(content: Content) -> some View {
        content
            .background(
                Capsule(style: .continuous)
                    .fill(tint ?? Color.white.opacity(0.11))
                    .overlay(
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.16), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.38), Color.white.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
            )
    }
}

/// Inner specular liquid-glass orb layered cleanly above the island's native Liquid Glass backdrop.
private struct LiquidGlassCircleModifier: ViewModifier {
    let tint: Color?
    let interactive: Bool

    func body(content: Content) -> some View {
        content
            .background(
                Circle()
                    .fill(tint ?? Color.white.opacity(0.11))
                    .overlay(
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.20), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.42), Color.white.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
            )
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

// MARK: - Tactile Interactive Liquid Glass Button Styles

private struct LiquidGlassOrbButtonStyle: ButtonStyle {
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        OrbBody(configuration: configuration, tint: tint)
    }

    private struct OrbBody: View {
        let configuration: Configuration
        let tint: Color?
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .frame(width: 28, height: 28)
                .modifier(LiquidGlassCircleModifier(tint: tint, interactive: true))
                .scaleEffect(configuration.isPressed ? 0.88 : (isHovered ? 1.07 : 1.0))
                .animation(.spring(response: 0.22, dampingFraction: 0.68), value: isHovered)
                .animation(.spring(response: 0.16, dampingFraction: 0.72), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

private struct LiquidGlassPillActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration)
    }

    private struct PillBody: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .modifier(LiquidGlassPillModifier(tint: nil, interactive: true))
                .scaleEffect(configuration.isPressed ? 0.93 : (isHovered ? 1.03 : 1.0))
                .animation(.spring(response: 0.20, dampingFraction: 0.70), value: isHovered)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Animated iOS Messages Typing Indicator Bubble

private struct iOSTypingIndicatorBubble: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            AnimatedGeminiSparkle(state: .thinking(""), audioLevel: 0, size: 12)
                .frame(width: 24, height: 24)
                .modifier(LiquidGlassCircleModifier(tint: nil, interactive: false))

            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { idx in
                        let wave = sin(t * 5.4 - Double(idx) * 0.75)
                        Circle()
                            .fill(Color.white.opacity(0.50 + 0.48 * max(0, wave)))
                            .frame(width: 6.5, height: 6.5)
                            .offset(y: CGFloat(-3.0 * max(0, wave)))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    UnevenRoundedRectangle(
                        cornerRadii: .init(topLeading: 18, bottomLeading: 6, bottomTrailing: 18, topTrailing: 18),
                        style: .continuous
                    )
                    .fill(Color.black.opacity(0.22))
                    .overlay(
                        UnevenRoundedRectangle(
                            cornerRadii: .init(topLeading: 18, bottomLeading: 6, bottomTrailing: 18, topTrailing: 18),
                            style: .continuous
                        )
                        .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75)
                    )
                )
            }
        }
    }
}
