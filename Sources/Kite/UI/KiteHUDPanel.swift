import SwiftUI
import AppKit

/// Ultra-clean, Google-inspired floating capsule prompt bar (`NSPanel`).
/// Minimal at rest — expands smoothly only when showing a response card, safety prompt, or activity log.
public struct KiteHUDView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    public var onOpenSettings: () -> Void

    @State private var showActivityDrawer = false
    @State private var isHoveringHUD = false
    @FocusState private var isPromptFocused: Bool

    public init(coordinator: KiteCoordinator, onOpenSettings: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        // Anchored at the TOP (MacBook notch) — cards drop cleanly downward from the notch capsule!
        VStack(spacing: 8) {
            // 1. Sleek Top-Notch Input Capsule
            HStack(spacing: 10) {
                // Stationary Google Gemini Star (spins/shuffles color only when active!)
                AnimatedGeminiSparkle(
                    state: coordinator.state,
                    audioLevel: max(coordinator.inputAudioLevel, coordinator.outputAudioLevel),
                    size: 22
                )
                .frame(width: 26, height: 26)
                .padding(.leading, 2)

                // Clean borderless prompt input
                TextField(promptPlaceholder, text: $coordinator.promptText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white)
                    .focused($isPromptFocused)
                    .onSubmit {
                        coordinator.submitPrompt()
                    }
                    .onChange(of: coordinator.promptText) { _, _ in
                        coordinator.noteHUDInteraction()
                    }

                // Subtle inline status tag only when working or region/live active
                if isBusy {
                    Text(coordinator.state.statusLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                        .frame(maxWidth: 115, alignment: .trailing)
                } else if coordinator.selectedRegion != nil {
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

                // Mic button (Dictate into box in Auto/Guide/Automate; Live Voice in Live mode)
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
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(micActive ? .white : .white.opacity(0.68))
                        .frame(width: 30, height: 30)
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

                // Minimal Tools & Mode Menu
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
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.62))
                        .frame(width: 28, height: 30)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28, height: 30)
                .help("Mode & Options (\(coordinator.mode.rawValue))")

                // Contextual Send / Stop button
                if isBusy {
                    Button {
                        coordinator.emergencyStop()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(GoogleGeminiPalette.red))
                    }
                    .buttonStyle(.plain)
                    .help("Stop (⌥Esc)")
                } else if hasPromptText {
                    Button {
                        coordinator.submitPrompt()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(GoogleGeminiPalette.blue))
                    }
                    .buttonStyle(.plain)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !coordinator.isSummoned)) { timeline in
                    let angle = (timeline.date.timeIntervalSinceReferenceDate * 18.0).truncatingRemainder(dividingBy: 360)
                    let flow = GoogleGeminiPalette.angularGradient(angleDegrees: angle)
                    ZStack {
                        Capsule(style: .continuous)
                            .stroke(flow, lineWidth: isActivelyEngaged ? 4.0 : 2.2)
                            .blur(radius: isActivelyEngaged ? 8 : 5)
                            .opacity(isActivelyEngaged ? 0.65 : 0.34)

                        Capsule(style: .continuous)
                            .fill(Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.95))

                        Capsule(style: .continuous)
                            .stroke(flow, lineWidth: isActivelyEngaged ? 1.5 : 1.1)
                            .opacity(isActivelyEngaged ? 0.92 : 0.58)
                    }
                    .shadow(color: .black.opacity(0.42), radius: 20, y: 10)
                }
            )
            .onHover { hovering in
                isHoveringHUD = hovering
                coordinator.setHUDHovered(hovering)
            }

            // 2. Compact Error Banner (drops below notch capsule)
            if case .error(let msg) = coordinator.state {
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
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(red: 0.16, green: 0.10, blue: 0.11).opacity(0.95))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(GoogleGeminiPalette.red.opacity(0.45), lineWidth: 1)
                        )
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // 3. Inline Safety Confirmation Card
            if let confirmation = coordinator.pendingConfirmation {
                safetyConfirmationCard(confirmation)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            // 3b. Multi-Step Autopilot Pause / Resume / Step-Through Control Bar (only while running)
            if coordinator.isAutomationRunning {
                automationControlCard
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            // 3c. Interactive Step-by-Step Walkthrough Navigator (only when a walkthrough is active)
            if !coordinator.activeWalkthroughSteps.isEmpty {
                walkthroughNavigatorCard
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            // 3d. Compact Guided Hover-Tour Pill (only while Kite Star is gliding spot-to-spot)
            if coordinator.isGuidedTourActive {
                guidedTourControlCard
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            // 4. Contextual Multi-Turn Notch Chat Window (with clickable Tour Slides & Walkthrough Steps!)
            if !coordinator.chatMessages.isEmpty && !showActivityDrawer {
                if coordinator.isChatExpanded {
                    notchChatCard
                        .onHover { hovering in
                            coordinator.setHUDHovered(hovering || isHoveringHUD)
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else {
                    Button {
                        coordinator.noteHUDInteraction()
                        withAnimation(.easeOut(duration: 0.16)) {
                            coordinator.isChatExpanded = true
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bubble.left.and.bubble.right.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(GoogleGeminiPalette.blue)
                            Text("Show Chat (\(coordinator.chatMessages.count))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.94))
                                .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                        )
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
            }

            // 5. Optional Activity Log Drawer
            if showActivityDrawer {
                activityDrawerCard
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            Spacer(minLength: 0)
        }
        .frame(width: 500, height: 500, alignment: .top)
        .padding(10)
        .animation(.easeOut(duration: 0.16), value: hasPromptText)
        .animation(.easeOut(duration: 0.18), value: coordinator.chatMessages.count)
        .animation(.easeOut(duration: 0.18), value: coordinator.isChatExpanded)
        .animation(.easeOut(duration: 0.18), value: coordinator.pendingConfirmation != nil)
        .animation(.easeOut(duration: 0.18), value: coordinator.isAutomationRunning)
        .animation(.easeOut(duration: 0.18), value: coordinator.currentWalkthroughIndex)
        .animation(.easeOut(duration: 0.18), value: coordinator.activeWalkthroughSteps.count)
        .animation(.easeOut(duration: 0.18), value: coordinator.isGuidedTourActive)
        .animation(.easeOut(duration: 0.18), value: coordinator.guidedTourIndex)
        .onAppear {
            isPromptFocused = true
            coordinator.noteHUDInteraction()
        }
    }

    // MARK: - Sub-Cards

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
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help("Run exactly 1 step, then pause again")

                Button {
                    coordinator.resumeAutomation()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(GoogleGeminiPalette.blue))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    coordinator.pauseAutomation()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }

            Button {
                coordinator.emergencyStop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(GoogleGeminiPalette.red))
            }
            .buttonStyle(.plain)
            .help("Stop automation (⌥Esc)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(
                            (coordinator.isAutomationPaused ? GoogleGeminiPalette.yellow : GoogleGeminiPalette.blue).opacity(0.45),
                            lineWidth: 1
                        )
                )
                .shadow(color: .black.opacity(0.32), radius: 12, y: 5)
        )
    }

    private var guidedTourControlCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GoogleGeminiPalette.blue)

            Text("Spot \(coordinator.guidedTourIndex + 1)/\(max(1, coordinator.guidedTourTotal))")
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(GoogleGeminiPalette.blue)
                .padding(.horizontal, 7)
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
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(GoogleGeminiPalette.blue))
            }
            .buttonStyle(.plain)

            Button {
                coordinator.stopGuidedTour(returnToCursor: true)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Stop tour (Esc)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(GoogleGeminiPalette.strokeGradient.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.32), radius: 12, y: 5)
        )
    }

    private var walkthroughNavigatorCard: some View {
        let total = coordinator.activeWalkthroughSteps.count
        let idx = min(max(coordinator.currentWalkthroughIndex, 0), max(0, total - 1))
        let step = coordinator.activeWalkthroughSteps[idx]

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("STEP \(step.stepNumber) OF \(total)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(GoogleGeminiPalette.blue)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(GoogleGeminiPalette.blue.opacity(0.18)))

                Text(step.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer()

                Button {
                    coordinator.finishWalkthrough()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .help("Close walkthrough (Esc)")
            }

            Text(step.detail)
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.9))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    coordinator.previousWalkthroughStep()
                } label: {
                    Label("Prev", systemImage: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(idx > 0 ? .white.opacity(0.9) : .white.opacity(0.3))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .disabled(idx == 0)

                Spacer()

                Button {
                    coordinator.nextWalkthroughStep()
                } label: {
                    HStack(spacing: 4) {
                        Text(idx + 1 < total ? "Next Step" : "Done")
                        Image(systemName: idx + 1 < total ? "chevron.right" : "checkmark")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(idx + 1 < total ? GoogleGeminiPalette.blue : GoogleGeminiPalette.green))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .stroke(GoogleGeminiPalette.strokeGradient.opacity(0.55), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.36), radius: 14, y: 6)
        )
    }

    private var notchChatCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Compact Chat Header
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(GoogleGeminiPalette.blue)
                Text("Chat")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.86))

                Spacer()

                if !coordinator.lastAssistantMessage.isEmpty && !coordinator.activeTargetAppName.isEmpty {
                    Button {
                        coordinator.insertLastResponseIntoActiveApp()
                    } label: {
                        Label("Insert", systemImage: "text.insert")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.09)))
                    }
                    .buttonStyle(.plain)
                    .help("Insert latest reply into \(coordinator.activeTargetAppName)")
                }

                if !coordinator.lastAssistantMessage.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(coordinator.lastAssistantMessage, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.68))
                    }
                    .buttonStyle(.plain)
                    .help("Copy latest reply")

                    Button {
                        coordinator.toggleSpeakCurrentResponse()
                    } label: {
                        Image(systemName: coordinator.isSpeakingReply ? "speaker.wave.3.fill" : "speaker.wave.2")
                            .font(.system(size: 11))
                            .foregroundStyle(coordinator.isSpeakingReply ? GoogleGeminiPalette.blue : .white.opacity(0.68))
                    }
                    .buttonStyle(.plain)
                    .help(coordinator.isSpeakingReply ? "Stop reading" : "Read aloud")
                }

                if !coordinator.annotations.isEmpty {
                    Button {
                        coordinator.clearAnnotations()
                    } label: {
                        Image(systemName: "viewfinder.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(GoogleGeminiPalette.blue)
                    }
                    .buttonStyle(.plain)
                    .help("Clear on-screen highlight")
                }

                Button {
                    coordinator.startNewChat()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .buttonStyle(.plain)
                .help("New Chat")

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        coordinator.isChatExpanded = false
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .help("Collapse chat")
            }

            Divider().overlay(Color.white.opacity(0.10))

            // Scrollable Multi-Turn Conversation with Persistent Clickable Slides
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(coordinator.chatMessages) { msg in
                            chatMessageBubble(msg)
                                .id(msg.id)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 295)
                .onChange(of: coordinator.chatMessages.count) { _, _ in
                    if let lastID = coordinator.chatMessages.last?.id {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: coordinator.chatMessages.last?.text) { _, _ in
                    if let lastID = coordinator.chatMessages.last?.id {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.13), lineWidth: 0.9)
                )
                .shadow(color: .black.opacity(0.38), radius: 18, y: 8)
        )
    }

    @ViewBuilder
    private func chatMessageBubble(_ msg: KiteChatMessage) -> some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 48)
                Text(msg.text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(GoogleGeminiPalette.blue.opacity(0.88))
                    )
                    .textSelection(.enabled)
            }
        } else {
            VStack(alignment: .leading, spacing: 7) {
                if !msg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(msg.text)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.93))
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }

                // Single highlight chip (click to re-highlight & glide Star there!)
                if let rect = msg.highlightRect, msg.tourStops.isEmpty, msg.walkthroughSteps.isEmpty {
                    Button {
                        coordinator.focusHighlight(rect: rect, label: msg.highlightLabel)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "scope")
                                .font(.system(size: 10))
                            Text(msg.highlightLabel ?? "Show Highlight")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(GoogleGeminiPalette.blue)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(GoogleGeminiPalette.blue.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                }

                // Persistent Clickable Tour Slides — ALL stops remain visible and clickable!
                if !msg.tourStops.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(msg.tourStops.enumerated()), id: \.element.id) { idx, stop in
                            let isActive = coordinator.activeHighlightedSlideID == stop.id
                            Button {
                                coordinator.noteHUDInteraction()
                                coordinator.focusTourStop(stop)
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .frame(width: 18, height: 18)
                                        .background(
                                            Circle().fill(isActive ? GoogleGeminiPalette.blue : Color.white.opacity(0.16))
                                        )
                                        .padding(.top, 1)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(stop.title)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                        Text(stop.callout)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.white.opacity(0.78))
                                            .lineLimit(3)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }

                                    Spacer(minLength: 4)

                                    Image(systemName: isActive ? "sparkles" : "arrow.up.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(isActive ? GoogleGeminiPalette.blue : .white.opacity(0.4))
                                        .padding(.top, 3)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(isActive ? GoogleGeminiPalette.blue.opacity(0.18) : Color.white.opacity(0.05))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .stroke(isActive ? GoogleGeminiPalette.blue.opacity(0.65) : Color.white.opacity(0.08), lineWidth: 0.9)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Persistent Clickable Walkthrough Steps — ALL steps remain visible and clickable!
                if !msg.walkthroughSteps.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(msg.walkthroughSteps.enumerated()), id: \.element.id) { idx, step in
                            let isActive = !coordinator.activeWalkthroughSteps.isEmpty && coordinator.currentWalkthroughIndex == idx
                            Button {
                                coordinator.noteHUDInteraction()
                                coordinator.focusWalkthroughStep(at: idx, in: msg.walkthroughSteps)
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Text("\(step.stepNumber)")
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .frame(width: 18, height: 18)
                                        .background(
                                            Circle().fill(isActive ? GoogleGeminiPalette.green : Color.white.opacity(0.16))
                                        )
                                        .padding(.top, 1)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(step.title)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                        Text(step.detail)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.white.opacity(0.78))
                                            .lineLimit(3)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }

                                    Spacer(minLength: 4)

                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(isActive ? GoogleGeminiPalette.green : .white.opacity(0.4))
                                        .padding(.top, 3)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(isActive ? GoogleGeminiPalette.green.opacity(0.16) : Color.white.opacity(0.05))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .stroke(isActive ? GoogleGeminiPalette.green.opacity(0.6) : Color.white.opacity(0.08), lineWidth: 0.9)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .padding(.trailing, 18)
        }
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
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(coordinator.activityLog.suffix(20)) { entry in
                        HStack(alignment: .top, spacing: 6) {
                            Text(entry.role.rawValue.uppercased())
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(roleColor(entry.role))
                                .frame(width: 46, alignment: .leading)
                            Text(entry.text)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.88))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .frame(maxHeight: 140)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.9)
                )
                .shadow(color: .black.opacity(0.36), radius: 14, y: 6)
        )
    }

    private func safetyConfirmationCard(_ confirmation: ActionConfirmation) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 18))
                .foregroundStyle(GoogleGeminiPalette.yellow)

            VStack(alignment: .leading, spacing: 2) {
                Text("Approve Action?")
                    .font(.system(size: 12, weight: .semibold))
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
            .tint(GoogleGeminiPalette.red)

            Button("Allow") {
                coordinator.resolveConfirmation(approved: true)
            }
            .buttonStyle(.borderedProminent)
            .tint(GoogleGeminiPalette.blue)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.14, green: 0.12, blue: 0.10).opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(GoogleGeminiPalette.yellow.opacity(0.6), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        )
    }

    // MARK: - Helpers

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
        isBusy || coordinator.isDictating || coordinator.isLiveSessionActive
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
            return "Tell Kite what to do…"
        case .liveVoice:
            return coordinator.isLiveSessionActive ? "Listening live…" : "Press mic for Gemini Live…"
        }
    }

    private func roleColor(_ role: ActivityEntry.Role) -> Color {
        switch role {
        case .user: return GoogleGeminiPalette.blue
        case .gemini: return GoogleGeminiPalette.green
        case .action: return GoogleGeminiPalette.yellow
        case .system: return GoogleGeminiPalette.red
        }
    }
}
