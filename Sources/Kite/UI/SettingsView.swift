import SwiftUI
import AppKit

public struct SettingsView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    public var onContinueToKite: (() -> Void)?
    public var onRelaunchApp: (() -> Void)?
    public var onOpenOnboarding: (() -> Void)?

    @State private var apiKeyDraft: String = ""
    @State private var revealAPIKey: Bool = false
    @State private var statusBanner: String?
    @State private var statusIsError: Bool = false
    @State private var isTestingConnection: Bool = false
    @State private var isFetchingModels: Bool = false
    @State private var discoveredActionModels: [String] = AppSettings.suggestedActionModels
    @State private var discoveredLiveModels: [String] = AppSettings.suggestedLiveModels
    @State private var gcloudAccount: String?
    @State private var isCheckingGCloud = false
    @State private var isVisible = false
    @State private var newMemoryDraft: String = ""
    @State private var newMemoryCategory: String = "preference"
    @State private var newWorkflowName: String = ""
    @State private var newWorkflowTrigger: String = ""
    @State private var newWorkflowInstructions: String = ""
    @State private var newWorkflowMode: KiteMode = .auto

    private let permissionPollTimer = Timer.publish(every: 2.0, on: .main, in: .common).autoconnect()

    public init(
        coordinator: KiteCoordinator,
        onContinueToKite: (() -> Void)? = nil,
        onRelaunchApp: (() -> Void)? = nil,
        onOpenOnboarding: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.onContinueToKite = onContinueToKite
        self.onRelaunchApp = onRelaunchApp
        self.onOpenOnboarding = onOpenOnboarding
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Header with live Sparkle preview
                    HStack(spacing: 14) {
                        AnimatedGeminiSparkle(state: .summoned, audioLevel: 0.15, size: 38)
                            .frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Kite")
                                .font(.title2.bold())
                            Text("Strictly Google / Gemini APIs · Live Voice, Screen Context & Computer Use")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    Divider()

                    // 1. Google Account / API Authentication
                    GroupBox("Google Authentication") {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("Auth Method", selection: $coordinator.settings.authMode) {
                                ForEach(GoogleAuthMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)

                            if coordinator.settings.authMode == .apiKey {
                                HStack {
                                    Group {
                                        if revealAPIKey {
                                            TextField("Paste Gemini API Key (AI Studio)", text: $apiKeyDraft)
                                        } else {
                                            SecureField("Paste Gemini API Key (AI Studio)", text: $apiKeyDraft)
                                        }
                                    }
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { saveKeyAction() }

                                    Button {
                                        revealAPIKey.toggle()
                                    } label: {
                                        Image(systemName: revealAPIKey ? "eye.slash" : "eye")
                                    }
                                    .buttonStyle(.borderless)
                                    .help(revealAPIKey ? "Hide API key" : "Show API key")

                                    Button("Save Key") {
                                        saveKeyAction()
                                    }
                                    .buttonStyle(.borderedProminent)

                                    Button(isTestingConnection ? "Testing…" : "Test") {
                                        testKeyAction()
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(isTestingConnection)
                                }

                                HStack(spacing: 8) {
                                    if coordinator.authManager.loadAPIKey() != nil {
                                        Label("API key saved", systemImage: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.green)
                                    } else {
                                        Text("Paste your Google AI Studio key or set GEMINI_API_KEY.")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Link("Get API Key", destination: URL(string: "https://aistudio.google.com/apikey")!)
                                        .font(.caption)
                                }
                            } else {
                                HStack {
                                    TextField("GCP Project ID", text: $coordinator.settings.vertexProjectID)
                                        .textFieldStyle(.roundedBorder)
                                    TextField("Region (e.g. us-central1)", text: $coordinator.settings.vertexLocation)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 155)
                                }

                                HStack {
                                    if let email = gcloudAccount {
                                        Label("Signed in: \(email)", systemImage: "checkmark.seal.fill")
                                            .foregroundStyle(.green)
                                            .font(.caption)
                                    } else {
                                        Text("Uses Google Cloud OAuth via `gcloud auth application-default login`.")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(isCheckingGCloud ? "Checking…" : "Check Google Account") {
                                        checkGCloud()
                                    }
                                    .disabled(isCheckingGCloud)
                                }
                            }

                            if let statusBanner {
                                HStack(spacing: 6) {
                                    Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                    Text(statusBanner)
                                }
                                .font(.caption)
                                .foregroundStyle(statusIsError ? .orange : .green)
                            }
                        }
                        .padding(8)
                    }

                    // 2. macOS System Permissions (placed prominently right under Auth!)
                    GroupBox {
                        VStack(spacing: 8) {
                            HStack {
                                Text("macOS Permissions")
                                    .font(.subheadline.bold())
                                Spacer()
                                Button("Reveal .app") {
                                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Show Kite.app in Finder so you can add (+) it in System Settings if needed.")

                                Button("Refresh") {
                                    coordinator.refreshPermissions()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                if let onRelaunchApp {
                                    Button("Relaunch App") {
                                        saveKeyIfDraftNonEmpty()
                                        onRelaunchApp()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("macOS often requires quitting & reopening after granting Screen Recording.")
                                }
                            }

                            Divider()

                            permissionRow(
                                title: "Screen Recording",
                                detail: "Required to see your screen. Enable in System Settings, then click Relaunch App.",
                                granted: coordinator.hasScreenPermission,
                                buttonTitle: "Open Settings",
                                request: {
                                    openPrivacyPane("Privacy_ScreenCapture")
                                }
                            )
                            Divider()
                            permissionRow(
                                title: "Accessibility",
                                detail: "Required for Computer Use clicks, typing & active window context",
                                granted: coordinator.hasAccessibilityPermission,
                                buttonTitle: "Open Settings",
                                request: {
                                    // Open System Settings directly instead of popping up repeated AX modal prompts
                                    openPrivacyPane("Privacy_Accessibility")
                                }
                            )
                            Divider()
                            permissionRow(
                                title: "Microphone",
                                detail: "Required for Gemini Live real-time voice",
                                granted: coordinator.hasMicrophonePermission,
                                buttonTitle: "Grant…",
                                request: {
                                    let status = LiveAudioEngine.microphoneAuthorizationStatus()
                                    if status == .denied || status == .restricted {
                                        openPrivacyPane("Privacy_Microphone")
                                    } else {
                                        Task {
                                            let granted = await LiveAudioEngine.requestMicrophonePermission()
                                            coordinator.refreshPermissions()
                                            if !granted {
                                                openPrivacyPane("Privacy_Microphone")
                                            }
                                        }
                                    }
                                }
                            )

                            Divider()
                            permissionRow(
                                title: "Speech Recognition",
                                detail: "Required for live voice dictation directly into the prompt box (⌥D)",
                                granted: coordinator.hasSpeechPermission,
                                buttonTitle: "Grant…",
                                request: {
                                    let status = DictationEngine.authorizationStatus()
                                    if status == .denied || status == .restricted {
                                        openPrivacyPane("Privacy_SpeechRecognition")
                                    } else {
                                        Task {
                                            let granted = await DictationEngine.requestSpeechPermission()
                                            coordinator.refreshPermissions()
                                            if !granted {
                                                openPrivacyPane("Privacy_SpeechRecognition")
                                            }
                                        }
                                    }
                                }
                            )

                            Divider()

                            HStack(spacing: 6) {
                                Image(systemName: "info.circle")
                                    .foregroundStyle(.secondary)
                                Text("Bundle ID: \(Bundle.main.bundleIdentifier ?? "unknown") · If a toggle is already on but shows ungranted, select it, click (−) to remove the old entry, then (+) to re-add Kite.app.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(8)
                    }

                    // 3. Gemini Models & Voice
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Gemini Models & Voice")
                                    .font(.subheadline.bold())
                                Spacer()
                                Button(isFetchingModels ? "Loading…" : "Load My Account Models") {
                                    fetchModelsAction()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(isFetchingModels)
                                .help("Query Google AI Studio for Live and Vision models enabled on your API key.")
                            }

                            Divider()

                            HStack {
                                Text("Live Voice Model")
                                    .frame(width: 150, alignment: .leading)
                                TextField("gemini-live-1", text: $coordinator.settings.liveModel)
                                    .textFieldStyle(.roundedBorder)
                                Menu("Presets") {
                                    ForEach(discoveredLiveModels, id: \.self) { m in
                                        Button(m) { coordinator.settings.liveModel = m }
                                    }
                                }
                                .frame(width: 85)
                            }

                            HStack {
                                Text("Action / Vision Model")
                                    .frame(width: 150, alignment: .leading)
                                TextField("gemini-2.5-flash", text: $coordinator.settings.actionModel)
                                    .textFieldStyle(.roundedBorder)
                                Menu("Presets") {
                                    ForEach(discoveredActionModels, id: \.self) { m in
                                        Button(m) { coordinator.settings.actionModel = m }
                                    }
                                }
                                .frame(width: 85)
                            }

                            Picker("Computer Use Tool Mode", selection: $coordinator.settings.computerUseAPIMode) {
                                ForEach(ComputerUseAPIMode.allCases) { m in
                                    Text(m.rawValue).tag(m)
                                }
                            }

                            Picker("Gemini Live Voice", selection: $coordinator.settings.voiceName) {
                                ForEach(AppSettings.availableVoices, id: \.self) { v in
                                    Text(v).tag(v)
                                }
                            }

                            Stepper(
                                "Max Autonomous Steps: \(coordinator.settings.maxAgentSteps)",
                                value: $coordinator.settings.maxAgentSteps,
                                in: 3...40
                            )
                        }
                        .padding(8)
                    }

                    // 4. Cursor Companion & Top Notch HUD
                    GroupBox("Cursor Companion & Notch HUD") {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(
                                "Google Gemini Star follows your cursor while active",
                                isOn: $coordinator.settings.followCursorWhenActive
                            )
                            Toggle(
                                "Show floating speech bubble next to the Star while responding",
                                isOn: $coordinator.settings.showCursorSpeechBubble
                            )
                            Toggle(
                                "Wiggle / shake cursor quickly to summon Gemini",
                                isOn: $coordinator.settings.enableCursorShakeSummon
                            )
                            Toggle(
                                "Speak replies aloud automatically",
                                isOn: $coordinator.settings.speakResponsesAloud
                            )
                            Stepper(
                                "Auto-hide notch bar after idle: \(Int(coordinator.settings.hudAutoHideSeconds))s",
                                value: $coordinator.settings.hudAutoHideSeconds,
                                in: 5...60,
                                step: 1
                            )
                            Stepper(
                                "Auto-hide cursor bubble after reply: \(Int(coordinator.settings.bubbleAutoHideSeconds))s",
                                value: $coordinator.settings.bubbleAutoHideSeconds,
                                in: 3...20,
                                step: 1
                            )
                            HStack {
                                Text("Cursor Star Size: \(Int(coordinator.settings.starSize))pt")
                                    .frame(width: 175, alignment: .leading)
                                Slider(value: $coordinator.settings.starSize, in: 18...34, step: 1)
                            }
                            HStack {
                                Text("Bubble Color Flow Speed: \(String(format: "%.1f×", coordinator.settings.bubbleColorSpeed))")
                                    .frame(width: 175, alignment: .leading)
                                Slider(value: $coordinator.settings.bubbleColorSpeed, in: 0.5...2.0, step: 0.1)
                            }
                        }
                        .padding(8)
                    }

                    // 5. Local Memory & Custom Saved Workflows (Milestone 4)
                    GroupBox("Local Memory & Saved Workflows") {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(
                                "Enable private local memory (stored only on this Mac in Application Support)",
                                isOn: $coordinator.settings.enableLocalMemory
                            )

                            HStack(spacing: 6) {
                                TextField("Add a preference or fact (e.g. \"Always write concise bullets\")", text: $newMemoryDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { addMemoryAction() }

                                Picker("", selection: $newMemoryCategory) {
                                    Text("Preference").tag("preference")
                                    Text("Fact").tag("fact")
                                    Text("Contact").tag("contact")
                                    Text("Context").tag("context")
                                }
                                .labelsHidden()
                                .frame(width: 98)

                                Button("Remember") {
                                    addMemoryAction()
                                }
                                .buttonStyle(.bordered)
                                .disabled(newMemoryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            if coordinator.memoryStore.memories.isEmpty {
                                Text("No memories saved yet. Tell Kite \"remember that…\" anytime or add one above.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(coordinator.memoryStore.memories) { item in
                                        HStack(spacing: 8) {
                                            Text(item.category.uppercased())
                                                .font(.system(size: 9.5, weight: .bold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                            Text(item.content)
                                                .font(.caption)
                                                .lineLimit(2)
                                            Spacer()
                                            Button {
                                                coordinator.memoryStore.deleteMemory(id: item.id)
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.borderless)
                                        }
                                    }
                                    HStack {
                                        Spacer()
                                        Button("Clear All Memories", role: .destructive) {
                                            coordinator.memoryStore.clearAllMemories()
                                        }
                                        .buttonStyle(.borderless)
                                        .font(.caption)
                                    }
                                }
                            }

                            Divider()

                            Text("Custom Saved Workflows (type /trigger in the notch bar or run from menu)")
                                .font(.caption.weight(.semibold))

                            HStack(spacing: 6) {
                                TextField("Name (e.g. Morning Brief)", text: $newWorkflowName)
                                    .textFieldStyle(.roundedBorder)
                                TextField("Trigger (e.g. morning)", text: $newWorkflowTrigger)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 135)
                                Picker("", selection: $newWorkflowMode) {
                                    Text("Auto").tag(KiteMode.auto)
                                    Text("Highlight").tag(KiteMode.guide)
                                    Text("Automate").tag(KiteMode.computerUse)
                                }
                                .labelsHidden()
                                .frame(width: 92)
                            }

                            HStack(spacing: 6) {
                                TextField("Instructions (optional {input} placeholder for extra text)", text: $newWorkflowInstructions)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { addWorkflowAction() }
                                Button("Save Workflow") {
                                    addWorkflowAction()
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(
                                    newWorkflowName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                    newWorkflowInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                )
                            }

                            ForEach(coordinator.memoryStore.workflows) { wf in
                                HStack(alignment: .top, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(wf.name)
                                                .font(.caption.weight(.semibold))
                                            Text("/\(wf.trigger)")
                                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(.blue)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(Color.blue.opacity(0.12)))
                                        }
                                        Text(wf.instructions)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    Spacer()
                                    Button("Run") {
                                        coordinator.runWorkflow(wf)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)

                                    Button {
                                        coordinator.memoryStore.deleteWorkflow(id: wf.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .padding(8)
                    }

                    // 6. Safety & Privacy (Freefall-style Guardrails)
                    GroupBox("Safety & Privacy Guardrails") {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(
                                "Require confirmation before sensitive/destructive actions (Pay, Delete, Send, Passwords)",
                                isOn: $coordinator.settings.requireConfirmationForSensitiveActions
                            )
                            Toggle(
                                "Black out password managers (1Password, Bitwarden, Apple Passwords, Keychain) from screenshots",
                                isOn: $coordinator.settings.blackoutSensitiveApps
                            )
                            Text("Global Hotkeys: ⌥Space summons/dismisses · ⌥D dictates · ⌥S selects region · ⌥Esc kills automation.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(8)
                    }

                    // 7. Updates & Onboarding (Milestone 6)
                    GroupBox("Updates & Welcome Guide") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Kite v\(ReleaseUpdateChecker.currentAppVersion)")
                                        .font(.subheadline.weight(.semibold))
                                    updateStatusLabel
                                }
                                Spacer()
                                if let onOpenOnboarding {
                                    Button("Welcome Guide") {
                                        onOpenOnboarding()
                                    }
                                    .buttonStyle(.bordered)
                                }
                                Button("Check for Updates") {
                                    Task { await coordinator.checkForUpdates() }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(coordinator.updateStatus == .checking)
                            }

                            if case .updateAvailable(let info) = coordinator.updateStatus {
                                HStack(spacing: 8) {
                                    if let dmg = info.dmgDownloadURL {
                                        Button("Download \(info.tagName) (.dmg)") {
                                            NSWorkspace.shared.open(dmg)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }
                                    Button("View Release Notes") {
                                        NSWorkspace.shared.open(info.releaseURL)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                        .padding(8)
                    }
                }
                .padding(20)
            }

            Divider()

            // Sticky Bottom Action Bar: Save & Launch Kite!
            HStack {
                Text("Tip: Press ⌥Space anytime to summon or hide Kite.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    saveKeyIfDraftNonEmpty()
                    onContinueToKite?()
                } label: {
                    Label("Start Kite", systemImage: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canLaunch)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.regularMaterial)
        }
        .frame(width: 600, height: 700)
        .onAppear {
            isVisible = true
            apiKeyDraft = coordinator.authManager.loadAPIKey() ?? ""
            coordinator.refreshPermissions()
            if coordinator.settings.authMode == .vertexOAuth {
                checkGCloud()
            }
        }
        .onDisappear {
            isVisible = false
        }
        .onReceive(permissionPollTimer) { _ in
            if isVisible && NSApp.windows.contains(where: { $0.title == "Kite Settings" && $0.isVisible }) {
                coordinator.refreshPermissions()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if isVisible && NSApp.windows.contains(where: { $0.title == "Kite Settings" && $0.isVisible }) {
                coordinator.refreshPermissions()
            }
        }
    }

    private var canLaunch: Bool {
        switch coordinator.settings.authMode {
        case .apiKey:
            let draftValid = !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return draftValid || coordinator.authManager.loadAPIKey() != nil
        case .vertexOAuth:
            return !coordinator.settings.vertexProjectID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func saveKeyIfDraftNonEmpty() {
        guard coordinator.settings.authMode == .apiKey else { return }
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            _ = coordinator.authManager.saveAPIKeyDetailed(trimmed)
        }
    }

    private func saveKeyAction() {
        let result = coordinator.authManager.saveAPIKeyDetailed(apiKeyDraft)
        statusIsError = !result.success
        statusBanner = result.success
            ? result.storageDescription
            : "\(result.storageDescription) \(result.errorDetail ?? "")"
    }

    private func testKeyAction() {
        saveKeyIfDraftNonEmpty()
        isTestingConnection = true
        statusBanner = nil
        Task {
            let result = await coordinator.authManager.testConnection(for: coordinator.settings)
            isTestingConnection = false
            switch result {
            case .success(let message):
                statusIsError = false
                statusBanner = message
            case .failure(let error):
                statusIsError = true
                statusBanner = error.localizedDescription
            }
        }
    }

    private func fetchModelsAction() {
        saveKeyIfDraftNonEmpty()
        isFetchingModels = true
        Task {
            do {
                let models = try await coordinator.authManager.fetchAvailableModels(for: coordinator.settings)
                discoveredActionModels = models.actionModels
                discoveredLiveModels = models.liveModels
                statusIsError = false
                statusBanner = "Loaded \(models.actionModels.count) Vision models & \(models.liveModels.count) Live models from your Google account."
            } catch {
                statusIsError = true
                statusBanner = error.localizedDescription
            }
            isFetchingModels = false
        }
    }

    private func permissionRow(
        title: String,
        detail: String,
        granted: Bool,
        buttonTitle: String = "Grant…",
        request: @escaping () -> Void
    ) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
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
                Button(buttonTitle, action: request)
                    .buttonStyle(.bordered)
            }
        }
    }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    @ViewBuilder
    private var updateStatusLabel: some View {
        switch coordinator.updateStatus {
        case .idle:
            Text("Checks GitHub Releases (FVTVLIX/Kite) on demand.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .checking:
            Text("Checking GitHub Releases…")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .upToDate(let current):
            Label("You're up to date (v\(current)).", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .updateAvailable(let info):
            Label("Update available: \(info.title)", systemImage: "arrow.down.circle.fill")
                .font(.caption)
                .foregroundStyle(.blue)
        case .failed(let msg):
            Label("Update check failed: \(msg)", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private func checkGCloud() {
        isCheckingGCloud = true
        Task {
            gcloudAccount = await coordinator.authManager.activeGCloudAccountEmail()
            isCheckingGCloud = false
        }
    }

    private func addMemoryAction() {
        let trimmed = newMemoryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        coordinator.memoryStore.addMemory(content: trimmed, category: newMemoryCategory)
        newMemoryDraft = ""
    }

    private func addWorkflowAction() {
        let name = newWorkflowName.trimmingCharacters(in: .whitespacesAndNewlines)
        let instructions = newWorkflowInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !instructions.isEmpty else { return }
        let trigger = newWorkflowTrigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? name : newWorkflowTrigger
        coordinator.memoryStore.upsertWorkflow(
            name: name,
            trigger: trigger,
            instructions: instructions,
            preferredMode: newWorkflowMode
        )
        newWorkflowName = ""
        newWorkflowTrigger = ""
        newWorkflowInstructions = ""
    }
}
