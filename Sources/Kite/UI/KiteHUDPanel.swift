import SwiftUI
import AppKit

/// Modern Dynamic Island / Liquid-Glass Top-Notch iOS Messages Conversation Window:
/// Springs smoothly out of the physical MacBook notch on hover (with authentic Apple spring bounce),
/// renders a frosted translucent dark-glass conversation feed on top + floating glass composer at the bottom,
/// and tucks snappily back into the notch when dismissed.
public struct KiteHUDView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    @ObservedObject public var notchMetrics: NotchWindowMetrics
    public var onOpenSettings: () -> Void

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

    /// Adaptive conversation height: compact (~268pt) when empty, smoothly expanding up to 480pt for longer chats.
    public static func adaptiveChatHeight(
        messages: [KiteChatMessage],
        hasInlineControlCards: Bool
    ) -> CGFloat {
        if messages.isEmpty {
            let extraControls: CGFloat = hasInlineControlCards ? 56 : 0
            return min(350, 268 + extraControls)
        }
        let msgCount = messages.count
        let slideCount = messages.reduce(0) { $0 + $1.tourStops.count + $1.walkthroughSteps.count }
        let textChars = messages.reduce(0) { $0 + $1.text.count }
        let estimated = CGFloat(205 + msgCount * 46 + slideCount * 50 + min(130, textChars / 9))
        let extraControls: CGFloat = hasInlineControlCards ? 54 : 0
        return min(480, max(296, estimated + extraControls))
    }

    private var adaptiveChatHeight: CGFloat {
        Self.adaptiveChatHeight(
            messages: coordinator.chatMessages,
            hasInlineControlCards: hasInlineControlCards
        )
    }

    private var isShown: Bool {
        notchMetrics.isPresented
    }

    private var islandAnimation: Animation {
        isShown
            ? .spring(response: 0.44, dampingFraction: 0.68, blendDuration: 0.10)
            : .spring(response: 0.28, dampingFraction: 0.80, blendDuration: 0.06)
    }

    public var body: some View {
        let topInset = notchMetrics.hasPhysicalNotch ? notchMetrics.notchHeight : 0

        VStack(spacing: 0) {
            popOutChatWindow(topNotchInset: topInset)
                .scaleEffect(
                    x: isShown ? 1.0 : 0.44,
                    y: isShown ? 1.0 : 0.14,
                    anchor: .top
                )
                .offset(y: isShown ? 0 : -12)
                .opacity(isShown ? 1.0 : 0.0)
                .blur(radius: isShown ? 0 : 3.5)
                .animation(islandAnimation, value: isShown)
                .onHover { hovering in
                    isHoveringHUD = hovering
                    coordinator.setHUDHovered(hovering)
                }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: adaptiveChatHeight)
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
            }
        }
        .onChange(of: isBusy) { wasBusy, nowBusy in
            if wasBusy && !nowBusy && coordinator.notchPresentation == .expanded {
                isPromptFocused = true
            }
        }
    }

    // MARK: - Modern Empty State (Editorial Glass Hero — Zero Legacy Chips)

    private var emptyChatWelcomeArea: some View {
        VStack(spacing: 11) {
            Spacer(minLength: 8)

            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                GoogleGeminiPalette.blue.opacity(0.28),
                                GoogleGeminiPalette.green.opacity(0.10),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 2,
                            endRadius: 34
                        )
                    )
                    .frame(width: 68, height: 68)

                Circle()
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.26), Color.white.opacity(0.06)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.8
                            )
                    )
                    .frame(width: 44, height: 44)

                AnimatedGeminiSparkle(state: coordinator.state, audioLevel: 0, size: 22)
                    .frame(width: 24, height: 24)
            }

            VStack(spacing: 3.5) {
                Text(
                    coordinator.activeTargetAppName.isEmpty
                        ? "What can I help with?"
                        : "Ready in \(coordinator.activeTargetAppName)"
                )
                .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)

                Text("Ask about your screen, automate tasks, or press ⌥D to speak")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.white.opacity(0.46))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 22)
    }

    // MARK: - Modern Liquid-Glass Dynamic Island Conversation Window

    private func popOutChatWindow(topNotchInset: CGFloat) -> some View {
        let isMergedNotch = topNotchInset > 0
        let windowShape = UnevenRoundedRectangle(
            cornerRadii: .init(
                topLeading: isMergedNotch ? 0 : 26,
                bottomLeading: 28,
                bottomTrailing: 28,
                topTrailing: isMergedNotch ? 0 : 26
            ),
            style: .continuous
        )

        return VStack(spacing: 0) {
            // Seamless matte-black bridge behind the physical MacBook camera housing
            if topNotchInset > 0 {
                Color.clear.frame(height: topNotchInset)
            }

            // A. Airy Modern Header (No Harsh Full-Width Divider!)
            modernHeaderBar
                .opacity(isShown ? 1.0 : 0.0)
                .offset(y: isShown ? 0 : -4)
                .animation(.easeOut(duration: 0.22).delay(isShown ? 0.05 : 0), value: isShown)

            // B. Scrollable iOS Messages Conversation Feed with Soft Edge Fade
            Group {
                if coordinator.chatMessages.isEmpty && !shouldShowTypingIndicator {
                    emptyChatWelcomeArea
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
                            .padding(.top, 10)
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
            .animation(.spring(response: 0.36, dampingFraction: 0.82).delay(isShown ? 0.06 : 0), value: isShown)

            // C. Inline Active Controls (Tour, Automation, Walkthrough, Safety, Error)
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

            // D. Floating Modern Glass Composer Dock (Bottom)
            modernFloatingComposer
                .opacity(isShown ? 1.0 : 0.0)
                .offset(y: isShown ? 0 : 8)
                .animation(.spring(response: 0.38, dampingFraction: 0.78).delay(isShown ? 0.07 : 0), value: isShown)
        }
        .frame(width: 468, height: adaptiveChatHeight + topNotchInset)
        .background(
            modernGlassBackdrop(shape: windowShape, isMergedNotch: isMergedNotch, topNotchInset: topNotchInset)
        )
        .clipShape(windowShape)
        .overlay(
            modernGlassBorderOverlay(shape: windowShape)
        )
        .shadow(color: .black.opacity(0.46), radius: 28, x: 0, y: 16)
        .shadow(color: GoogleGeminiPalette.blue.opacity(isActivelyEngaged ? 0.24 : 0.08), radius: 20, x: 0, y: 6)
        .padding(.top, isMergedNotch ? 0 : 4)
    }

    // MARK: - Multi-Layer Frosted Liquid-Glass Backdrop & Border

    private func modernGlassBackdrop(
        shape: UnevenRoundedRectangle,
        isMergedNotch: Bool,
        topNotchInset: CGFloat
    ) -> some View {
        ZStack(alignment: .top) {
            // 1. Real macOS frosted translucency behind window
            NotchGlassEffectView(material: .hudWindow, blendingMode: .behindWindow)

            // 2. Rich deep obsidian-midnight glass veil
            LinearGradient(
                colors: [
                    Color(red: 0.035, green: 0.040, blue: 0.058).opacity(0.88),
                    Color(red: 0.055, green: 0.062, blue: 0.088).opacity(0.82),
                    Color(red: 0.042, green: 0.048, blue: 0.070).opacity(0.88)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // 3. Soft top-center ambient Gemini aurora glow radiating subtly below the notch
            RadialGradient(
                colors: [
                    GoogleGeminiPalette.blue.opacity(isActivelyEngaged ? 0.22 : 0.11),
                    Color(red: 0.42, green: 0.28, blue: 0.88).opacity(isActivelyEngaged ? 0.10 : 0.04),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.08),
                startRadius: 10,
                endRadius: 230
            )

            // 4. Pure matte-black top bridge on notched MacBooks so the hardware camera housing melts in invisibly
            if isMergedNotch && topNotchInset > 0 {
                LinearGradient(
                    colors: [Color.black, Color.black.opacity(0.85), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: topNotchInset + 14)
            }
        }
        .clipShape(shape)
    }

    private func modernGlassBorderOverlay(shape: UnevenRoundedRectangle) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isShown || !isActivelyEngaged)) { timeline in
            let angle = (timeline.date.timeIntervalSinceReferenceDate * 22.0).truncatingRemainder(dividingBy: 360)
            let flow = GoogleGeminiPalette.angularGradient(angleDegrees: angle)
            ZStack {
                // Crisp specular glass rim
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.20),
                            Color.white.opacity(0.08),
                            Color.white.opacity(0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )

                // Soft animated 4-color Gemini rim glow when thinking, listening, or acting
                if isActivelyEngaged {
                    shape.strokeBorder(flow, lineWidth: 1.4)
                        .opacity(0.85)
                }
            }
        }
    }

    // MARK: - Modern Header Bar

    private var modernHeaderBar: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.08))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6))
                    .frame(width: 28, height: 28)
                AnimatedGeminiSparkle(
                    state: coordinator.state,
                    audioLevel: max(coordinator.inputAudioLevel, coordinator.outputAudioLevel),
                    size: 16
                )
                .frame(width: 18, height: 18)
            }

            HStack(spacing: 7) {
                Text("Kite")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.96))

                // Compact live status / active app pill
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 5.5, height: 5.5)
                    Text(chatHeaderSubtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6)
                        )
                )
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                if !coordinator.annotations.isEmpty {
                    Button {
                        coordinator.clearAnnotations()
                    } label: {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(GoogleGeminiPalette.blue)
                    }
                    .buttonStyle(GlassCircleButtonStyle(tint: GoogleGeminiPalette.blue.opacity(0.16)))
                    .help("Clear on-screen highlight")
                }

                if !coordinator.chatMessages.isEmpty {
                    Button {
                        coordinator.noteHUDInteraction()
                        coordinator.startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    .buttonStyle(GlassCircleButtonStyle())
                    .help("New Chat")
                }

                Button {
                    coordinator.dismiss()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .buttonStyle(GlassCircleButtonStyle())
                .help("Tuck into Notch (Esc / ⌥Space)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 11)
        .padding(.bottom, 8)
    }

    // MARK: - Floating Modern Glass Composer Dock

    private var modernFloatingComposer: some View {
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
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.white.opacity(isPromptFocused ? 0.11 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        isPromptFocused
                            ? GoogleGeminiPalette.blue.opacity(0.55)
                            : Color.white.opacity(0.15),
                        lineWidth: isPromptFocused ? 1.1 : 0.8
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

    // MARK: - Modern iOS Message Bubbles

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
            cornerRadii: .init(topLeading: 19, bottomLeading: 19, bottomTrailing: 6, topTrailing: 19),
            style: .continuous
        )
        return HStack {
            Spacer(minLength: 68)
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
                                Color(red: 0.11, green: 0.54, blue: 1.0),
                                Color(red: 0.02, green: 0.42, blue: 0.95)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.28), Color.white.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
                )
                .shadow(color: GoogleGeminiPalette.blue.opacity(0.28), radius: 10, x: 0, y: 4)
                .textSelection(.enabled)
        }
    }

    private func assistantChatBubble(_ msg: KiteChatMessage, isLatestAssistant: Bool) -> some View {
        let bubbleShape = UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: 19, bottomLeading: 6, bottomTrailing: 19, topTrailing: 19),
            style: .continuous
        )
        return HStack(alignment: .bottom, spacing: 8) {
            // Subtle Kite avatar anchored at bottom-left like modern assistant chat UIs
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.08))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6))
                    .frame(width: 22, height: 22)
                GeminiSparkleShape(innerRatio: 0.50)
                    .fill(GoogleGeminiPalette.angularGradient(angleDegrees: -35))
                    .frame(width: 11.5, height: 11.5)
            }
            .padding(.bottom, isLatestAssistant && !msg.text.isEmpty ? 24 : 2)

            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 9) {
                    if !msg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(msg.text)
                            .font(.system(size: 13.2, weight: .regular))
                            .foregroundStyle(.white.opacity(0.95))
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
                            .foregroundStyle(GoogleGeminiPalette.blue)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(GoogleGeminiPalette.blue.opacity(0.16))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(GoogleGeminiPalette.blue.opacity(0.32), lineWidth: 0.7)
                                    )
                            )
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
                    bubbleShape.fill(Color.white.opacity(0.085))
                )
                .overlay(
                    bubbleShape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.16), Color.white.opacity(0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                )

                if isLatestAssistant && !msg.text.isEmpty {
                    latestAssistantQuickActions(msg.text)
                }
            }
            Spacer(minLength: 22)
        }
    }

    private func tourSlideRow(_ stop: GuidedTourStop, index: Int) -> some View {
        let isActive = coordinator.activeHighlightedSlideID == stop.id
        let cardShape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button {
            coordinator.noteHUDInteraction()
            coordinator.focusTourStop(stop)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 19, height: 19)
                    .background(Circle().fill(isActive ? GoogleGeminiPalette.blue : Color.white.opacity(0.16)))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(stop.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(stop.callout)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: isActive ? "sparkles" : "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isActive ? GoogleGeminiPalette.blue : .white.opacity(0.45))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                cardShape
                    .fill(isActive ? GoogleGeminiPalette.blue.opacity(0.18) : Color.black.opacity(0.24))
                    .overlay(cardShape.strokeBorder(isActive ? GoogleGeminiPalette.blue.opacity(0.65) : Color.white.opacity(0.09), lineWidth: 0.8))
            )
        }
        .buttonStyle(.plain)
    }

    private func walkthroughStepRow(_ step: WalkthroughStep, index: Int, allSteps: [WalkthroughStep]) -> some View {
        let isActive = !coordinator.activeWalkthroughSteps.isEmpty && coordinator.currentWalkthroughIndex == index
        let cardShape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button {
            coordinator.noteHUDInteraction()
            coordinator.focusWalkthroughStep(at: index, in: allSteps)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text("\(step.stepNumber)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 19, height: 19)
                    .background(Circle().fill(isActive ? GoogleGeminiPalette.green : Color.white.opacity(0.16)))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(step.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isActive ? GoogleGeminiPalette.green : .white.opacity(0.45))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                cardShape
                    .fill(isActive ? GoogleGeminiPalette.green.opacity(0.16) : Color.black.opacity(0.24))
                    .overlay(cardShape.strokeBorder(isActive ? GoogleGeminiPalette.green.opacity(0.60) : Color.white.opacity(0.09), lineWidth: 0.8))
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
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                }
                .buttonStyle(GlassPillActionButtonStyle())
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .buttonStyle(GlassPillActionButtonStyle())

            Button {
                coordinator.toggleSpeakCurrentResponse()
            } label: {
                Image(systemName: coordinator.isSpeakingReply ? "speaker.wave.3.fill" : "speaker.wave.2")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(coordinator.isSpeakingReply ? GoogleGeminiPalette.blue : .white.opacity(0.70))
            }
            .buttonStyle(GlassPillActionButtonStyle())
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
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(GoogleGeminiPalette.blue)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(GoogleGeminiPalette.blue.opacity(0.18)))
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
                .foregroundStyle(micActive ? .white : .white.opacity(0.72))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(
                        micActive
                            ? (coordinator.isDictating ? GoogleGeminiPalette.red : GoogleGeminiPalette.blue)
                            : Color.white.opacity(0.06)
                    )
                )
        }
        .buttonStyle(.plain)
        .scaleEffect(micActive ? 1.06 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.65), value: micActive)
        .help(coordinator.mode == .liveVoice ? "Toggle Live Voice" : "Dictate (⌥D)")
    }

    private func toolsMenuButton(icon: String) -> some View {
        Menu {
            Section("Mode") {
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
            }
            Divider()
            if !coordinator.memoryStore.workflows.isEmpty {
                Menu {
                    ForEach(coordinator.memoryStore.workflows) { wf in
                        Button {
                            coordinator.noteHUDInteraction()
                            coordinator.runWorkflow(wf)
                        } label: {
                            Label("\(wf.name) (/\(wf.trigger))", systemImage: "bolt.fill")
                        }
                    }
                } label: {
                    Label("Run Workflow", systemImage: "bolt")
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
            Button {
                coordinator.dismiss()
            } label: {
                Label("Hide (⌥Space)", systemImage: "xmark")
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.84))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 32, height: 32)
        .background(
            Circle()
                .fill(Color.white.opacity(0.08))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        )
        .help("Mode & Tools (\(coordinator.mode.rawValue))")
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
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(GoogleGeminiPalette.red)
                            .shadow(color: GoogleGeminiPalette.red.opacity(0.42), radius: 8, y: 2)
                    )
            }
            .buttonStyle(.plain)
            .help("Stop (⌥Esc)")
        } else {
            Button {
                coordinator.submitPrompt()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(hasPromptText ? .white : .white.opacity(0.40))
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(
                                hasPromptText
                                    ? LinearGradient(
                                        colors: [Color(red: 0.14, green: 0.56, blue: 1.0), Color(red: 0.04, green: 0.44, blue: 0.96)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    : LinearGradient(
                                        colors: [Color.white.opacity(0.10), Color.white.opacity(0.08)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(hasPromptText ? 0.24 : 0.10), lineWidth: 0.7)
                            )
                            .shadow(color: hasPromptText ? GoogleGeminiPalette.blue.opacity(0.45) : .clear, radius: 8, y: 2)
                    )
            }
            .buttonStyle(.plain)
            .scaleEffect(hasPromptText ? 1.04 : 0.96)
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
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer()
            Button {
                coordinator.state = .summoned
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.22, green: 0.10, blue: 0.11).opacity(0.88))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(GoogleGeminiPalette.red.opacity(0.45), lineWidth: 0.9)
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
                        .foregroundStyle(.white.opacity(0.68))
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
                        .background(Capsule().fill(Color.white.opacity(0.12)))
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
                        .background(Capsule().fill(GoogleGeminiPalette.blue))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    coordinator.pauseAutomation()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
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
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder((coordinator.isAutomationPaused ? GoogleGeminiPalette.yellow : GoogleGeminiPalette.blue).opacity(0.45), lineWidth: 0.85)
                )
        )
    }

    private var guidedTourControlCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GoogleGeminiPalette.blue)

            Text("Spot \(coordinator.guidedTourIndex + 1)/\(max(1, coordinator.guidedTourTotal))")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(GoogleGeminiPalette.blue)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(Capsule().fill(GoogleGeminiPalette.blue.opacity(0.16)))

            Text(coordinator.guidedTourCurrentTitle)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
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
                    .background(Capsule().fill(GoogleGeminiPalette.blue))
            }
            .buttonStyle(.plain)

            Button {
                coordinator.stopGuidedTour(returnToCursor: true)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(width: 21, height: 21)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(GoogleGeminiPalette.strokeGradient.opacity(0.45), lineWidth: 0.85)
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
                .background(Capsule().fill(GoogleGeminiPalette.green.opacity(0.16)))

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
                    .background(Circle().fill(Color.white.opacity(0.08)))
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
                    .background(Capsule().fill(idx + 1 < total ? GoogleGeminiPalette.blue : GoogleGeminiPalette.green))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(GoogleGeminiPalette.green.opacity(0.45), lineWidth: 0.85)
                )
        )
    }

    private var activityDrawerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Activity")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Button {
                    showActivityDrawer = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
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
                                .foregroundStyle(.white.opacity(0.86))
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
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.32))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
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
                    .foregroundStyle(.white.opacity(0.78))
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
            .tint(GoogleGeminiPalette.blue)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.18, green: 0.14, blue: 0.09).opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(GoogleGeminiPalette.yellow.opacity(0.55), lineWidth: 0.9)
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
        if isBusy { return GoogleGeminiPalette.blue }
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
        return coordinator.mode.rawValue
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

// MARK: - Native Frosted macOS Behind-Window Glass View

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

// MARK: - Tactile Hover-Reactive Glass Button Styles

private struct GlassCircleButtonStyle: ButtonStyle {
    var tint: Color = Color.white.opacity(0.08)

    func makeBody(configuration: Configuration) -> some View {
        GlassCircleButtonBody(configuration: configuration, tint: tint)
    }

    private struct GlassCircleButtonBody: View {
        let configuration: Configuration
        let tint: Color
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(isHovered ? Color.white.opacity(0.15) : tint)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(isHovered ? 0.22 : 0.10), lineWidth: 0.7)
                        )
                )
                .scaleEffect(configuration.isPressed ? 0.90 : (isHovered ? 1.05 : 1.0))
                .animation(.spring(response: 0.22, dampingFraction: 0.70), value: isHovered)
                .animation(.spring(response: 0.18, dampingFraction: 0.75), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

private struct GlassPillActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        GlassPillActionBody(configuration: configuration)
    }

    private struct GlassPillActionBody: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(isHovered ? 0.14 : 0.07))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(isHovered ? 0.20 : 0.09), lineWidth: 0.65)
                        )
                )
                .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
                .animation(.spring(response: 0.20, dampingFraction: 0.72), value: isHovered)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Animated iOS Messages Typing Indicator Bubble

private struct iOSTypingIndicatorBubble: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.08))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6))
                    .frame(width: 22, height: 22)
                AnimatedGeminiSparkle(state: .thinking(""), audioLevel: 0, size: 12)
                    .frame(width: 14, height: 14)
            }

            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { idx in
                        let wave = sin(t * 5.4 - Double(idx) * 0.75)
                        Circle()
                            .fill(Color.white.opacity(0.45 + 0.48 * max(0, wave)))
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
                    .fill(Color.white.opacity(0.09))
                    .overlay(
                        UnevenRoundedRectangle(
                            cornerRadii: .init(topLeading: 18, bottomLeading: 6, bottomTrailing: 18, topTrailing: 18),
                            style: .continuous
                        )
                        .strokeBorder(Color.white.opacity(0.13), lineWidth: 0.7)
                    )
                )
            }
        }
    }
}
