import SwiftUI
import AppKit

/// Clean 3-step first-run onboarding wizard guiding new users through:
/// 1) Welcome & shortcuts overview
/// 2) Google Gemini API Key / Vertex AI connection
/// 3) macOS Permissions & Launch
public struct OnboardingView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    public var onComplete: () -> Void
    public var onOpenFullSettings: () -> Void

    @State private var step: Int = 0
    @State private var apiKeyDraft: String = ""
    @State private var revealKey: Bool = false
    @State private var isTesting: Bool = false
    @State private var testMessage: String?
    @State private var testIsError: Bool = false

    private let permissionTimer = Timer.publish(every: 2.0, on: .main, in: .common).autoconnect()

    public init(
        coordinator: KiteCoordinator,
        onComplete: @escaping () -> Void,
        onOpenFullSettings: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.onComplete = onComplete
        self.onOpenFullSettings = onOpenFullSettings
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top step indicator
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { idx in
                    Capsule()
                        .fill(idx <= step ? GoogleGeminiPalette.blue : Color.secondary.opacity(0.22))
                        .frame(height: 4)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)

            Group {
                switch step {
                case 0: welcomeStep
                case 1: connectGeminiStep
                default: permissionsStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 28)
            .padding(.vertical, 20)

            Divider()

            // Footer navigation
            HStack {
                if step > 0 {
                    Button("Back") {
                        withAnimation(.easeInOut(duration: 0.18)) { step -= 1 }
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button("Full Settings…") {
                        onOpenFullSettings()
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if step < 2 {
                    Button(step == 0 ? "Get Started" : "Continue") {
                        if step == 1 { saveKeyIfNeeded() }
                        withAnimation(.easeInOut(duration: 0.18)) { step += 1 }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                } else {
                    Button {
                        saveKeyIfNeeded()
                        coordinator.settings.hasCompletedOnboarding = true
                        onComplete()
                    } label: {
                        Label("Start Using Kite", systemImage: "sparkles")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(.regularMaterial)
        }
        .frame(width: 540, height: 500)
        .onAppear {
            apiKeyDraft = coordinator.authManager.loadAPIKey() ?? ""
            coordinator.refreshPermissions()
        }
        .onReceive(permissionTimer) { _ in
            if step == 2 {
                coordinator.refreshPermissions()
            }
        }
    }

    // MARK: - Step 1: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 4)

            AnimatedGeminiSparkle(state: .summoned, audioLevel: 0, size: 54)
                .frame(width: 66, height: 66)

            VStack(spacing: 6) {
                Text("Welcome to Kite")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                Text("Your lightweight macOS cursor companion & desktop pilot powered by Google Gemini.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }

            VStack(alignment: .leading, spacing: 10) {
                featureRow(icon: "sparkles", color: GoogleGeminiPalette.blue, title: "Cursor Star & Top-Notch Capsule (⌥Space)", detail: "Ask about anything under your pointer with real-time streaming answers.")
                featureRow(icon: "waveform", color: GoogleGeminiPalette.red, title: "Voice Dictation (⌥D) & Region Lasso (⌥S)", detail: "Speak naturally or drag around any area on screen to explain or act on it.")
                featureRow(icon: "bolt.fill", color: GoogleGeminiPalette.green, title: "Actions, Local Memory & /Workflows", detail: "Draft emails, add Notes/Reminders, remember preferences, and run saved workflows.")
                featureRow(icon: "shield.lefthalf.filled", color: GoogleGeminiPalette.yellow, title: "Private & Safe by Default (⌥Esc Kill Switch)", detail: "Password managers are blacked out automatically; sensitive actions ask first.")
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))

            Spacer(minLength: 4)
        }
    }

    // MARK: - Step 2: Connect Gemini

    private var connectGeminiStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect Google Gemini")
                .font(.title3.bold())
            Text("Kite talks directly from your Mac to Google's Gemini APIs using your own credentials—no third-party servers.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Picker("Auth Method", selection: $coordinator.settings.authMode) {
                ForEach(GoogleAuthMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if coordinator.settings.authMode == .apiKey {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Group {
                            if revealKey {
                                TextField("Paste your Google AI Studio API Key", text: $apiKeyDraft)
                            } else {
                                SecureField("Paste your Google AI Studio API Key", text: $apiKeyDraft)
                            }
                        }
                        .textFieldStyle(.roundedBorder)

                        Button {
                            revealKey.toggle()
                        } label: {
                            Image(systemName: revealKey ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)

                        Button(isTesting ? "Testing…" : "Save & Test") {
                            testConnectionAction()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isTesting || apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    HStack {
                        Label("Stored locally in macOS Keychain (never shared)", systemImage: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Link("Get a Free API Key →", destination: URL(string: "https://aistudio.google.com/apikey")!)
                            .font(.caption.weight(.semibold))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Google Cloud Project ID", text: $coordinator.settings.vertexProjectID)
                        .textFieldStyle(.roundedBorder)
                    TextField("Vertex AI Region (e.g. us-central1)", text: $coordinator.settings.vertexLocation)
                        .textFieldStyle(.roundedBorder)
                    Text("Make sure you've signed in via `gcloud auth application-default login`.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let testMessage {
                HStack(spacing: 6) {
                    Image(systemName: testIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    Text(testMessage)
                }
                .font(.caption)
                .foregroundStyle(testIsError ? .orange : .green)
            }

            Spacer()
        }
    }

    // MARK: - Step 3: Permissions

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Enable macOS Permissions")
                .font(.title3.bold())
            Text("Grant Screen Recording and Accessibility so Kite can see your active window and click or insert text when you ask.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(spacing: 10) {
                permCard(
                    title: "Screen Recording",
                    detail: "Lets Kite see the window or area you ask about.",
                    granted: coordinator.hasScreenPermission,
                    actionTitle: "Open Settings"
                ) {
                    openPrivacyPane("Privacy_ScreenCapture")
                }

                permCard(
                    title: "Accessibility",
                    detail: "Lets Kite inspect controls under your cursor and perform actions.",
                    granted: coordinator.hasAccessibilityPermission,
                    actionTitle: "Open Settings"
                ) {
                    openPrivacyPane("Privacy_Accessibility")
                }

                permCard(
                    title: "Microphone",
                    detail: "Optional — enables Voice Dictation (\(coordinator.settings.hotkeys.dictate.displayString)) and Live Voice.",
                    granted: coordinator.hasMicrophonePermission,
                    actionTitle: "Grant"
                ) {
                    Task {
                        let ok = await LiveAudioEngine.requestMicrophonePermission()
                        coordinator.refreshPermissions()
                        if !ok { openPrivacyPane("Privacy_Microphone") }
                    }
                }

                permCard(
                    title: "Speech Recognition",
                    detail: "Optional — transcribes voice dictation directly into the notch bar.",
                    granted: coordinator.hasSpeechPermission,
                    actionTitle: "Grant"
                ) {
                    Task {
                        let ok = await DictationEngine.requestSpeechPermission()
                        coordinator.refreshPermissions()
                        if !ok { openPrivacyPane("Privacy_SpeechRecognition") }
                    }
                }
            }

            Button {
                coordinator.performNotchHaptic(.alignment)
                if !coordinator.isSummoned {
                    coordinator.summon()
                }
                Task { @MainActor in
                    await coordinator.glideCompanion(to: NormalizedPoint(x: 500, y: 260), duration: 0.42)
                    coordinator.cursorBubbleText = "Hi! Hover the top notch or press \(coordinator.settings.hotkeys.summon.displayString) anytime."
                    coordinator.scheduleBubbleAutoHide(for: coordinator.cursorBubbleText, isQuickActionCompletion: true)
                }
            } label: {
                Label("Preview Kite Demo", systemImage: "play.circle")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 4)

            Spacer()
        }
    }

    // MARK: - Helpers

    private func featureRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func permCard(
        title: String,
        detail: String,
        granted: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(granted ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Text("Granted")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func saveKeyIfNeeded() {
        guard coordinator.settings.authMode == .apiKey else { return }
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            _ = coordinator.authManager.saveAPIKeyDetailed(trimmed)
        }
    }

    private func testConnectionAction() {
        saveKeyIfNeeded()
        isTesting = true
        testMessage = nil
        Task {
            let res = await coordinator.authManager.testConnection(for: coordinator.settings)
            isTesting = false
            switch res {
            case .success(let msg):
                testIsError = false
                testMessage = msg
            case .failure(let err):
                testIsError = true
                testMessage = err.localizedDescription
            }
        }
    }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
