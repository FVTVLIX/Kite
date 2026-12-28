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

            // 4. Clean Minimal Response Card (drops below the notch capsule)
            if !coordinator.lastAssistantMessage.isEmpty && !showActivityDrawer {
                responseCard
                    .onHover { hovering in
                        coordinator.setHUDHovered(hovering || isHoveringHUD)
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            // 5. Optional Activity Log Drawer
            if showActivityDrawer {
                activityDrawerCard
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            Spacer(minLength: 0)
        }
        .frame(width: 500, height: 340, alignment: .top)
        .padding(10)
        .animation(.easeOut(duration: 0.16), value: hasPromptText)
        .animation(.easeOut(duration: 0.18), value: coordinator.lastAssistantMessage)
        .animation(.easeOut(duration: 0.18), value: coordinator.pendingConfirmation != nil)
        .onAppear {
            isPromptFocused = true
            coordinator.noteHUDInteraction()
        }
    }

    // MARK: - Sub-Cards

    private var responseCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                Text(coordinator.lastAssistantMessage)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.white.opacity(0.93))
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 145)

            HStack(spacing: 10) {
                if !coordinator.activeTargetAppName.isEmpty {
                    Button {
                        coordinator.insertLastResponseIntoActiveApp()
                    } label: {
                        Label("Insert", systemImage: "text.insert")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(Color.white.opacity(0.09)))
                    }
                    .buttonStyle(.plain)
                    .help("Insert response into \(coordinator.activeTargetAppName)")
                }

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(coordinator.lastAssistantMessage, forType: .string)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .buttonStyle(.plain)

                Button {
                    coordinator.toggleSpeakCurrentResponse()
                } label: {
                    Image(systemName: coordinator.isSpeakingReply ? "speaker.wave.3.fill" : "speaker.wave.2")
                        .font(.system(size: 11))
                        .foregroundStyle(coordinator.isSpeakingReply ? GoogleGeminiPalette.blue : .white.opacity(0.65))
                }
                .buttonStyle(.plain)
                .help(coordinator.isSpeakingReply ? "Stop reading" : "Read aloud")

                Spacer()

                if !coordinator.annotations.isEmpty {
                    Button("Clear Highlight") {
                        coordinator.clearAnnotations()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .buttonStyle(.plain)
                }

                Button {
                    coordinator.dismissResponseCard()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.9)
                )
                .shadow(color: .black.opacity(0.36), radius: 16, y: 6)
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
