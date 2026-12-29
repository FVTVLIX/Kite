import SwiftUI
import AppKit

/// Dynamic Island / HeyClicky-style Top-Notch Companion HUD:
/// - `.peeking`: Sleek matte-dark lip peeking smoothly out of the top notch on hover (click or linger to expand).
/// - `.expanded`: Clean notch-merged prompt capsule (with app-aware quick chips) that blooms seamlessly
///   into an adaptive-height iOS Messages-style chat window (bubbles on top, composer bar pinned at the bottom).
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

    private var showPopOutChat: Bool {
        coordinator.notchPresentation == .expanded
            && !coordinator.chatMessages.isEmpty
            && coordinator.isChatExpanded
    }

    /// Adaptive conversation height: compact for 1-2 short messages, smoothly expanding up to 468pt for longer chats.
    private var adaptiveChatHeight: CGFloat {
        let msgCount = coordinator.chatMessages.count
        let slideCount = coordinator.chatMessages.reduce(0) { $0 + $1.tourStops.count + $1.walkthroughSteps.count }
        let textChars = coordinator.chatMessages.reduce(0) { $0 + $1.text.count }
        let estimated = CGFloat(190 + msgCount * 42 + slideCount * 48 + min(120, textChars / 9))
        let extraControls: CGFloat = hasInlineControlCards ? 52 : 0
        return min(468, max(276, estimated + extraControls))
    }

    public var body: some View {
        Group {
            if coordinator.notchPresentation == .peeking {
                notchPeekLip
                    .onHover { hovering in
                        isHoveringHUD = hovering
                        coordinator.setHUDHovered(hovering)
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                expandedNotchContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: coordinator.notchPresentation)
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: showPopOutChat)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: adaptiveChatHeight)
        .animation(.easeOut(duration: 0.16), value: hasPromptText)
        .animation(.easeOut(duration: 0.18), value: coordinator.chatMessages.count)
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isPromptFocused = true
                }
            }
        }
        .onChange(of: showPopOutChat) { _, popped in
            if popped {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isPromptFocused = true
                }
            }
        }
        .onChange(of: isBusy) { wasBusy, nowBusy in
            if wasBusy && !nowBusy && showPopOutChat {
                isPromptFocused = true
            }
        }
    }

    // MARK: - 1. Dynamic Island / HeyClicky Notch Peek Lip

    private var notchPeekLip: some View {
        let topPad = notchMetrics.hasPhysicalNotch ? notchMetrics.notchHeight : 0
        let lipShape = UnevenRoundedRectangle(
            cornerRadii: .init(
                topLeading: notchMetrics.hasPhysicalNotch ? 0 : 16,
                bottomLeading: 20,
                bottomTrailing: 20,
                topTrailing: notchMetrics.hasPhysicalNotch ? 0 : 16
            ),
            style: .continuous
        )

        return VStack(spacing: 0) {
            if topPad > 0 {
                Color.clear.frame(height: topPad)
            }
            HStack(spacing: 9) {
                AnimatedGeminiSparkle(
                    state: coordinator.state,
                    audioLevel: max(coordinator.inputAudioLevel, coordinator.outputAudioLevel),
                    size: 17
                )
                .frame(width: 20, height: 20)

                Text(peekLabel)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    coordinator.summon()
                    coordinator.toggleDictation()
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("Dictate (⌥D)")

                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(width: 248)
        .background(
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let angle = (timeline.date.timeIntervalSinceReferenceDate * 20.0).truncatingRemainder(dividingBy: 360)
                let flow = GoogleGeminiPalette.angularGradient(angleDegrees: angle)
                ZStack {
                    lipShape.fill(Color(red: 0.06, green: 0.065, blue: 0.085).opacity(0.98))
                    lipShape.stroke(flow, lineWidth: 1.1).opacity(0.55)
                }
            }
        )
        .clipShape(lipShape)
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        .shadow(color: GoogleGeminiPalette.blue.opacity(0.18), radius: 10, y: 3)
        .contentShape(lipShape)
        .onTapGesture {
            coordinator.summon()
        }
    }

    private var peekLabel: String {
        if !coordinator.chatMessages.isEmpty {
            return "Kite Chat (\(coordinator.chatMessages.count))"
        }
        return "Ask Kite…"
    }

    // MARK: - 2. Expanded Notch Content (Compact Capsule or Adaptive iOS Chat)

    private var expandedNotchContent: some View {
        let topClearance = notchMetrics.hasPhysicalNotch ? (notchMetrics.notchHeight + 6) : 6
        return VStack(spacing: 8) {
            if showPopOutChat {
                popOutChatWindow(topNotchInset: notchMetrics.hasPhysicalNotch ? notchMetrics.notchHeight : 0)
                    .onHover { hovering in
                        isHoveringHUD = hovering
                        coordinator.setHUDHovered(hovering)
                    }
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.94, anchor: .top).combined(with: .opacity),
                        removal: .scale(scale: 0.96, anchor: .top).combined(with: .opacity)
                    ))
            } else {
                VStack(spacing: 8) {
                    compactNotchCapsule
                        .onHover { hovering in
                            isHoveringHUD = hovering
                            coordinator.setHUDHovered(hovering)
                        }

                    if case .error(let msg) = coordinator.state {
                        errorBanner(msg)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if let confirmation = coordinator.pendingConfirmation {
                        safetyConfirmationCard(confirmation)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if coordinator.isAutomationRunning {
                        automationControlCard
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if coordinator.isGuidedTourActive {
                        guidedTourControlCard
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if !coordinator.activeWalkthroughSteps.isEmpty {
                        walkthroughNavigatorCard
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if shouldShowSmartChips {
                        smartQuickChipsBar
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if !coordinator.chatMessages.isEmpty && !coordinator.isChatExpanded {
                        Button {
                            coordinator.noteHUDInteraction()
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                coordinator.isChatExpanded = true
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bubble.left.and.bubble.right.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(GoogleGeminiPalette.blue)
                                Text("Open Chat (\(coordinator.chatMessages.count))")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.9))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .background(
                                Capsule()
                                    .fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.95))
                                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                                    .shadow(color: .black.opacity(0.32), radius: 10, y: 4)
                            )
                        }
                        .buttonStyle(.plain)
                        .transition(.opacity)
                    }

                    if showActivityDrawer {
                        activityDrawerCard
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.top, topClearance)
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 0)
        }
        .frame(width: 496, alignment: .top)
    }

    private var shouldShowSmartChips: Bool {
        !showPopOutChat
            && !hasPromptText
            && !isBusy
            && !coordinator.isDictating
            && !coordinator.isLiveSessionActive
            && !coordinator.isAutomationRunning
            && !coordinator.isGuidedTourActive
            && coordinator.activeWalkthroughSteps.isEmpty
            && coordinator.pendingConfirmation == nil
            && coordinator.chatMessages.isEmpty
            && !showActivityDrawer
    }

    private var smartQuickChipsBar: some View {
        let chips = SmartContextSuggestions.chips(
            forAppName: coordinator.activeTargetAppName,
            hasSelectedRegion: coordinator.selectedRegion != nil
        )
        return HStack(spacing: 6) {
            ForEach(chips) { chip in
                Button {
                    coordinator.runContextChip(chip)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: chip.systemImage)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(GoogleGeminiPalette.blue)
                        Text(chip.title)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.92))
                            .overlay(Capsule().stroke(Color.white.opacity(0.13), lineWidth: 0.8))
                            .shadow(color: .black.opacity(0.26), radius: 8, y: 3)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 3. Compact Top-Notch Prompt Capsule

    private var compactNotchCapsule: some View {
        HStack(spacing: 10) {
            AnimatedGeminiSparkle(
                state: coordinator.state,
                audioLevel: max(coordinator.inputAudioLevel, coordinator.outputAudioLevel),
                size: 22
            )
            .frame(width: 26, height: 26)
            .padding(.leading, 2)

            TextField(promptPlaceholder, text: $coordinator.promptText)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(.white)
                .focused($isPromptFocused)
                .onSubmit { coordinator.submitPrompt() }
                .onChange(of: coordinator.promptText) { _, _ in
                    coordinator.noteHUDInteraction()
                }

            if isBusy {
                Text(coordinator.state.statusLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .frame(maxWidth: 110, alignment: .trailing)
            } else if coordinator.selectedRegion != nil {
                selectedRegionBadge
            }

            micButton
            toolsMenuButton(icon: "ellipsis")
            sendOrStopButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: coordinator.notchPresentation != .expanded)) { timeline in
                let angle = (timeline.date.timeIntervalSinceReferenceDate * 18.0).truncatingRemainder(dividingBy: 360)
                let flow = GoogleGeminiPalette.angularGradient(angleDegrees: angle)
                ZStack {
                    Capsule(style: .continuous)
                        .stroke(flow, lineWidth: isActivelyEngaged ? 4.0 : 2.2)
                        .blur(radius: isActivelyEngaged ? 8 : 5)
                        .opacity(isActivelyEngaged ? 0.65 : 0.34)

                    Capsule(style: .continuous)
                        .fill(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.96))

                    Capsule(style: .continuous)
                        .stroke(flow, lineWidth: isActivelyEngaged ? 1.5 : 1.1)
                        .opacity(isActivelyEngaged ? 0.92 : 0.58)
                }
                .shadow(color: .black.opacity(0.42), radius: 20, y: 10)
            }
        )
    }

    // MARK: - 4. Notch-Connected Adaptive iOS Messages Conversation Window

    private func popOutChatWindow(topNotchInset: CGFloat) -> some View {
        let isMergedNotch = topNotchInset > 0
        let windowShape = UnevenRoundedRectangle(
            cornerRadii: .init(
                topLeading: isMergedNotch ? 8 : 22,
                bottomLeading: 22,
                bottomTrailing: 22,
                topTrailing: isMergedNotch ? 8 : 22
            ),
            style: .continuous
        )

        return VStack(spacing: 0) {
            // Seamless matte-black top clearance behind the physical MacBook camera notch
            if topNotchInset > 0 {
                Color.clear.frame(height: topNotchInset)
            }

            // A. Clean iOS-Style Top Header Bar
            HStack(spacing: 10) {
                AnimatedGeminiSparkle(
                    state: coordinator.state,
                    audioLevel: max(coordinator.inputAudioLevel, coordinator.outputAudioLevel),
                    size: 19
                )
                .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Kite")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(chatHeaderSubtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isBusy ? GoogleGeminiPalette.blue : .white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer()

                if !coordinator.annotations.isEmpty {
                    Button {
                        coordinator.clearAnnotations()
                    } label: {
                        Image(systemName: "viewfinder.circle")
                            .font(.system(size: 13))
                            .foregroundStyle(GoogleGeminiPalette.blue)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(GoogleGeminiPalette.blue.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help("Clear on-screen highlight")
                }

                Button {
                    coordinator.noteHUDInteraction()
                    coordinator.startNewChat()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("New Chat")

                Button {
                    coordinator.noteHUDInteraction()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        coordinator.isChatExpanded = false
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.68))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("Collapse to Notch Bar")

                Button {
                    coordinator.dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("Retract into Notch (⌥Space)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.025))

            Divider().overlay(Color.white.opacity(0.08))

            // B. Scrollable iOS Messages Conversation Feed (Messages on Top!)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(coordinator.chatMessages.enumerated()), id: \.element.id) { idx, msg in
                            let isLatestAssistant = msg.role == .assistant && idx == coordinator.chatMessages.count - 1
                            iOSChatBubbleRow(msg, isLatestAssistant: isLatestAssistant)
                                .id(msg.id)
                        }

                        if shouldShowTypingIndicator {
                            iOSTypingIndicatorBubble()
                                .id("kite-typing-indicator")
                                .transition(.scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }

            Divider().overlay(Color.white.opacity(0.08))

            // D. Bottom iOS-Style Composer Bar (Chat Text Box at the Bottom!)
            HStack(spacing: 8) {
                toolsMenuButton(icon: "plus")

                HStack(spacing: 6) {
                    TextField("Message Kite…", text: $coordinator.promptText)
                        .textFieldStyle(.plain)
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
                .padding(.leading, 12)
                .padding(.trailing, 5)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                        )
                )

                sendOrStopButton
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.black.opacity(0.22))
        }
        .frame(width: 472, height: adaptiveChatHeight + topNotchInset)
        .background(
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: coordinator.notchPresentation != .expanded)) { timeline in
                let angle = (timeline.date.timeIntervalSinceReferenceDate * 15.0).truncatingRemainder(dividingBy: 360)
                let flow = GoogleGeminiPalette.angularGradient(angleDegrees: angle)
                ZStack {
                    windowShape.fill(Color(red: 0.068, green: 0.075, blue: 0.098).opacity(0.97))
                    windowShape.stroke(flow, lineWidth: isActivelyEngaged ? 1.5 : 1.0)
                        .opacity(isActivelyEngaged ? 0.82 : 0.42)
                }
            }
        )
        .clipShape(windowShape)
        .shadow(color: .black.opacity(0.50), radius: 26, x: 0, y: 14)
        .shadow(color: GoogleGeminiPalette.blue.opacity(isActivelyEngaged ? 0.22 : 0.10), radius: 18, x: 0, y: 4)
        .padding(.top, isMergedNotch ? 0 : 4)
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

    // MARK: - iOS Message Bubbles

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
            cornerRadii: .init(topLeading: 17, bottomLeading: 17, bottomTrailing: 5, topTrailing: 17),
            style: .continuous
        )
        return HStack {
            Spacer(minLength: 62)
            Text(text)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.white)
                .lineSpacing(1.8)
                .padding(.horizontal, 13)
                .padding(.vertical, 8.5)
                .background(
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.08, green: 0.50, blue: 1.0),
                                Color(red: 0.20, green: 0.44, blue: 0.96)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .shadow(color: GoogleGeminiPalette.blue.opacity(0.25), radius: 6, y: 2)
                .textSelection(.enabled)
        }
    }

    private func assistantChatBubble(_ msg: KiteChatMessage, isLatestAssistant: Bool) -> some View {
        let bubbleShape = UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: 17, bottomLeading: 5, bottomTrailing: 17, topTrailing: 17),
            style: .continuous
        )
        return HStack(alignment: .bottom, spacing: 7) {
            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 8) {
                    if !msg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(msg.text)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(.white.opacity(0.94))
                            .lineSpacing(2)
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
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(Capsule().fill(GoogleGeminiPalette.blue.opacity(0.16)))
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
                        .fill(Color.white.opacity(0.10))
                        .overlay(bubbleShape.stroke(Color.white.opacity(0.09), lineWidth: 0.7))
                )

                if isLatestAssistant && !msg.text.isEmpty {
                    latestAssistantQuickActions(msg.text)
                }
            }
            Spacer(minLength: 32)
        }
    }

    private func tourSlideRow(_ stop: GuidedTourStop, index: Int) -> some View {
        let isActive = coordinator.activeHighlightedSlideID == stop.id
        let cardShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            coordinator.noteHUDInteraction()
            coordinator.focusTourStop(stop)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(isActive ? GoogleGeminiPalette.blue : Color.white.opacity(0.18)))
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
                    .foregroundStyle(isActive ? GoogleGeminiPalette.blue : .white.opacity(0.45))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                cardShape
                    .fill(isActive ? GoogleGeminiPalette.blue.opacity(0.20) : Color.black.opacity(0.22))
                    .overlay(cardShape.stroke(isActive ? GoogleGeminiPalette.blue.opacity(0.70) : Color.white.opacity(0.08), lineWidth: 0.9))
            )
        }
        .buttonStyle(.plain)
    }

    private func walkthroughStepRow(_ step: WalkthroughStep, index: Int, allSteps: [WalkthroughStep]) -> some View {
        let isActive = !coordinator.activeWalkthroughSteps.isEmpty && coordinator.currentWalkthroughIndex == index
        let cardShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            coordinator.noteHUDInteraction()
            coordinator.focusWalkthroughStep(at: index, in: allSteps)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text("\(step.stepNumber)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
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
                    .foregroundStyle(isActive ? GoogleGeminiPalette.green : .white.opacity(0.45))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                cardShape
                    .fill(isActive ? GoogleGeminiPalette.green.opacity(0.18) : Color.black.opacity(0.22))
                    .overlay(cardShape.stroke(isActive ? GoogleGeminiPalette.green.opacity(0.65) : Color.white.opacity(0.08), lineWidth: 0.9))
            )
        }
        .buttonStyle(.plain)
    }

    private func latestAssistantQuickActions(_ text: String) -> some View {
        HStack(spacing: 10) {
            if !coordinator.activeTargetAppName.isEmpty {
                Button {
                    coordinator.insertLastResponseIntoActiveApp()
                } label: {
                    Label("Insert", systemImage: "text.insert")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .buttonStyle(.plain)
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .buttonStyle(.plain)

            Button {
                coordinator.toggleSpeakCurrentResponse()
            } label: {
                Image(systemName: coordinator.isSpeakingReply ? "speaker.wave.3.fill" : "speaker.wave.2")
                    .font(.system(size: 10.5))
                    .foregroundStyle(coordinator.isSpeakingReply ? GoogleGeminiPalette.blue : .white.opacity(0.60))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 6)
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
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(GoogleGeminiPalette.blue.opacity(0.16)))
        }
        .buttonStyle(.plain)
        .help("Click to clear selected region")
    }

    private var micButton: some View {
        Button {
            coordinator.noteHUDInteraction()
            if coordinator.mode == .liveVoice {
                coordinator.toggleLiveSession()
            } else {
                coordinator.toggleDictation()
            }
        } label: {
            let micActive = coordinator.mode == .liveVoice ? coordinator.isLiveSessionActive : coordinator.isDictating
            Image(systemName: micActive ? "mic.fill" : "mic")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(micActive ? .white : .white.opacity(0.68))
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
                withAnimation(.easeInOut(duration: 0.16)) {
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
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(icon == "plus" ? 0.08 : 0.0)))
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 28, height: 28)
        .help("Mode & Tools (\(coordinator.mode.rawValue))")
    }

    @ViewBuilder
    private var sendOrStopButton: some View {
        if isBusy {
            Button {
                coordinator.emergencyStop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 29, height: 29)
                    .background(Circle().fill(GoogleGeminiPalette.red))
            }
            .buttonStyle(.plain)
            .help("Stop (⌥Esc)")
        } else {
            Button {
                coordinator.submitPrompt()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 29, height: 29)
                    .background(Circle().fill(hasPromptText ? GoogleGeminiPalette.blue : Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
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
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(red: 0.19, green: 0.10, blue: 0.11).opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(GoogleGeminiPalette.red.opacity(0.45), lineWidth: 1)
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
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke((coordinator.isAutomationPaused ? GoogleGeminiPalette.yellow : GoogleGeminiPalette.blue).opacity(0.45), lineWidth: 0.9)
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
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(GoogleGeminiPalette.strokeGradient.opacity(0.45), lineWidth: 0.9)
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
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(GoogleGeminiPalette.green.opacity(0.45), lineWidth: 0.9)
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
            Divider().overlay(Color.white.opacity(0.10))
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
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.black.opacity(0.32))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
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
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(red: 0.16, green: 0.13, blue: 0.09).opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(GoogleGeminiPalette.yellow.opacity(0.55), lineWidth: 0.9)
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

    private var chatHeaderSubtitle: String {
        if coordinator.isGuidedTourActive {
            return "Hovering Spot \(coordinator.guidedTourIndex + 1)/\(max(1, coordinator.guidedTourTotal))"
        }
        if coordinator.isDictating {
            return "Listening…"
        }
        if isBusy {
            return coordinator.state.statusLabel
        }
        if !coordinator.activeTargetAppName.isEmpty {
            return "\(coordinator.mode.rawValue) · \(coordinator.activeTargetAppName)"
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

    private var promptPlaceholder: String {
        if coordinator.isDictating {
            return "Listening…"
        }
        switch coordinator.mode {
        case .auto:
            return "Ask Kite or tell it what to do…"
        case .guide:
            return "Ask Kite about your screen…"
        case .computerUse:
            return "What should Kite automate?"
        case .liveVoice:
            return coordinator.isLiveSessionActive ? "Live voice active · or type…" : "Start Live Voice or type…"
        }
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

// MARK: - Animated iOS Messages Typing Indicator Bubble

private struct iOSTypingIndicatorBubble: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { idx in
                    let wave = sin(t * 5.2 - Double(idx) * 0.75)
                    Circle()
                        .fill(Color.white.opacity(0.45 + 0.45 * max(0, wave)))
                        .frame(width: 6.5, height: 6.5)
                        .offset(y: CGFloat(-2.5 * max(0, wave)))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: 17, bottomLeading: 5, bottomTrailing: 17, topTrailing: 17),
                    style: .continuous
                )
                .fill(Color.white.opacity(0.10))
            )
        }
    }
}
