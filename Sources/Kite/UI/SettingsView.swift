import SwiftUI
import AppKit

public enum KiteSettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case gemini = "Gemini"
    case memory = "Memory"
    case shortcuts = "Shortcuts"
    case privacy = "Privacy"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .general: return "sparkles"
        case .gemini: return "key.horizontal"
        case .memory: return "bolt.circle"
        case .shortcuts: return "keyboard"
        case .privacy: return "lock.shield"
        }
    }
}

public struct SettingsView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    public var onContinueToKite: (() -> Void)?
    public var onRelaunchApp: (() -> Void)?
    public var onOpenOnboarding: (() -> Void)?

    @State private var selectedTab: KiteSettingsTab = .general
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
    @State private var showNewWorkflowForm: Bool = false
    @State private var newWorkflowName: String = ""
    @State private var newWorkflowTrigger: String = ""
    @State private var newWorkflowInstructions: String = ""
    @State private var newWorkflowMode: KiteMode = .auto
    @State private var newWorkflowHotkey: Int = 0
    @State private var launchAtLoginEnabled: Bool = LaunchAtLoginService.isEnabled
    @State private var launchAtLoginError: String?
    @State private var showNewRuleForm: Bool = false
    @State private var newRuleAppMatch: String = ""
    @State private var newRuleMode: KiteMode = .guide
    @State private var newRuleInstructions: String = ""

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
            // Native macOS Preferences-Style Top Tab Bar
            topTabBar

            Divider()

            // Tab Content (Native macOS Sequoia `.formStyle(.grouped)` rounded bubble cards)
            Group {
                switch selectedTab {
                case .general:
                    generalTab
                case .gemini:
                    geminiTab
                case .memory:
                    memoryTab
                case .shortcuts:
                    shortcutsTab
                case .privacy:
                    privacyTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Clean Footer Bar
            footerBar
        }
        .frame(width: 560, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            isVisible = true
            apiKeyDraft = coordinator.authManager.loadAPIKey() ?? ""
            launchAtLoginEnabled = LaunchAtLoginService.isEnabled
            coordinator.refreshPermissions()
            if !coordinator.authManager.hasValidConfiguration(for: coordinator.settings) {
                selectedTab = .gemini
            }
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
        .onChange(of: coordinator.updateStatus) { _, newValue in
            if newValue == .checking {
                selectedTab = .general
            }
        }
    }

    // MARK: - Top Tab Bar

    private var topTabBar: some View {
        HStack(spacing: 6) {
            ForEach(KiteSettingsTab.allCases) { tab in
                let isSelected = selectedTab == tab
                let showDot = (tab == .privacy && (!coordinator.hasScreenPermission || !coordinator.hasAccessibilityPermission))
                    || (tab == .gemini && !canLaunch)

                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                                .frame(width: 24, height: 20)
                            if showDot {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 6, height: 6)
                                    .offset(x: 4, y: -2)
                            }
                        }
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 72, height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Tab 1: General

    private var generalTab: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    AnimatedGeminiSparkle(state: .summoned, audioLevel: 0, size: 32)
                        .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Kite for macOS")
                                .font(.headline)
                            Text("v\(ReleaseUpdateChecker.currentAppVersion)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.14)))
                        }
                        updateStatusLabel
                    }
                    Spacer()
                    if let onOpenOnboarding {
                        Button("Guide") {
                            onOpenOnboarding()
                        }
                        .controlSize(.small)
                    }
                    Button("Updates") {
                        Task { await coordinator.checkForUpdates() }
                    }
                    .controlSize(.small)
                    .disabled(coordinator.updateStatus == .checking)
                }

                if case .updateAvailable(let info) = coordinator.updateStatus {
                    HStack(spacing: 8) {
                        Label("New release \(info.tagName) available", systemImage: "arrow.down.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.blue)
                        Spacer()
                        if let dmg = info.dmgDownloadURL {
                            Button("Download .dmg") {
                                NSWorkspace.shared.open(dmg)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        Button("Notes") {
                            NSWorkspace.shared.open(info.releaseURL)
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("Cursor Companion") {
                Toggle("Launch Kite at Login", isOn: Binding(
                    get: { launchAtLoginEnabled },
                    set: { newValue in
                        switch LaunchAtLoginService.setEnabled(newValue) {
                        case .success(let actual):
                            launchAtLoginEnabled = actual
                            launchAtLoginError = nil
                        case .failure(let err):
                            launchAtLoginEnabled = LaunchAtLoginService.isEnabled
                            launchAtLoginError = err.localizedDescription
                        }
                    }
                ))
                if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Toggle("Star follows cursor", isOn: $coordinator.settings.followCursorWhenActive)
                Toggle("Show streaming cursor bubble", isOn: $coordinator.settings.showCursorSpeechBubble)
                Toggle("Hover into top notch to open Kite", isOn: $coordinator.settings.enableNotchHoverPeek)
                Toggle("Auto-hide notch when cursor leaves", isOn: $coordinator.settings.autoHideOnHoverLeave)
                Toggle("Speak replies aloud", isOn: $coordinator.settings.speakResponsesAloud)
            }

            Section("Notch Liquid Glass & Layout") {
                Picker("Glass Style", selection: $coordinator.settings.notchGlassStyle) {
                    ForEach(NotchGlassStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                Picker("Accent Tint", selection: $coordinator.settings.notchTint) {
                    ForEach(NotchTintPreset.allCases) { preset in
                        Text(preset.rawValue).tag(preset)
                    }
                }
                Picker("Notch Size", selection: $coordinator.settings.notchSize) {
                    ForEach(NotchSizePreset.allCases) { size in
                        Text(size.rawValue).tag(size)
                    }
                }
                Picker("Spring Animation", selection: $coordinator.settings.notchAnimationStyle) {
                    ForEach(NotchAnimationStyle.allCases) { anim in
                        Text(anim.rawValue).tag(anim)
                    }
                }
                Toggle("Show live activity wings in idle notch", isOn: $coordinator.settings.enableLiveNotchActivity)
                Toggle("Private clipboard history (skips password managers)", isOn: $coordinator.settings.enableClipboardHistory)
                Toggle("Trackpad haptic feedback on notch", isOn: $coordinator.settings.enableNotchHaptics)
            }

            Section("Appearance & Auto-Hide") {
                LabeledContent("Cursor Star Size") {
                    HStack(spacing: 8) {
                        Slider(value: $coordinator.settings.starSize, in: 18...34, step: 1)
                            .frame(width: 150)
                        Text("\(Int(coordinator.settings.starSize))pt")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }

                LabeledContent("Bubble Color Flow") {
                    HStack(spacing: 8) {
                        Slider(value: $coordinator.settings.bubbleColorSpeed, in: 0.5...2.0, step: 0.1)
                            .frame(width: 150)
                        Text(String(format: "%.1f×", coordinator.settings.bubbleColorSpeed))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }

                Stepper(
                    "Auto-hide cursor bubble after \(Int(coordinator.settings.bubbleAutoHideSeconds))s",
                    value: $coordinator.settings.bubbleAutoHideSeconds,
                    in: 3...20,
                    step: 1
                )
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 2: Gemini

    private var geminiTab: some View {
        Form {
            Section("Google Authentication") {
                Picker("Method", selection: $coordinator.settings.authMode) {
                    ForEach(GoogleAuthMode.allCases) { mode in
                        Text(mode == .apiKey ? "AI Studio Key" : "Vertex AI (OAuth)").tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if coordinator.settings.authMode == .apiKey {
                    HStack(spacing: 6) {
                        Group {
                            if revealAPIKey {
                                TextField("Paste Gemini API Key", text: $apiKeyDraft)
                            } else {
                                SecureField("Paste Gemini API Key", text: $apiKeyDraft)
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

                        Button("Save") {
                            saveKeyAction()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button(isTestingConnection ? "Testing…" : "Test") {
                            testKeyAction()
                        }
                        .controlSize(.small)
                        .disabled(isTestingConnection)
                    }

                    HStack {
                        if coordinator.authManager.loadAPIKey() != nil {
                            Label("Key stored in macOS Keychain", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        } else {
                            Text("Paste an AI Studio key or set GEMINI_API_KEY.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Link("Get API Key →", destination: URL(string: "https://aistudio.google.com/apikey")!)
                            .font(.caption)
                    }
                } else {
                    TextField("GCP Project ID", text: $coordinator.settings.vertexProjectID)
                    TextField("Region", text: $coordinator.settings.vertexLocation)

                    HStack {
                        if let email = gcloudAccount {
                            Label("Signed in: \(email)", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                                .font(.caption)
                        } else {
                            Text("Uses `gcloud auth application-default login`.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(isCheckingGCloud ? "Checking…" : "Check Account") {
                            checkGCloud()
                        }
                        .controlSize(.small)
                        .disabled(isCheckingGCloud)
                    }
                }

                if let statusBanner {
                    Label(statusBanner, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(statusIsError ? .orange : .green)
                }
            }

            Section {
                LabeledContent("Action & Vision") {
                    HStack(spacing: 6) {
                        TextField("gemini-2.5-flash", text: $coordinator.settings.actionModel)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 195)
                        Menu("Presets") {
                            ForEach(discoveredActionModels, id: \.self) { m in
                                Button(m) { coordinator.settings.actionModel = m }
                            }
                        }
                        .controlSize(.small)
                        .frame(width: 78)
                    }
                }

                LabeledContent("Live Voice") {
                    HStack(spacing: 6) {
                        TextField("gemini-live-1", text: $coordinator.settings.liveModel)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 195)
                        Menu("Presets") {
                            ForEach(discoveredLiveModels, id: \.self) { m in
                                Button(m) { coordinator.settings.liveModel = m }
                            }
                        }
                        .controlSize(.small)
                        .frame(width: 78)
                    }
                }

                Picker("Tool Mode", selection: $coordinator.settings.computerUseAPIMode) {
                    ForEach(ComputerUseAPIMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }

                Picker("Voice", selection: $coordinator.settings.voiceName) {
                    ForEach(AppSettings.availableVoices, id: \.self) { v in
                        Text(v).tag(v)
                    }
                }

                Stepper(
                    "Max Autonomous Steps: \(coordinator.settings.maxAgentSteps)",
                    value: $coordinator.settings.maxAgentSteps,
                    in: 3...40
                )
            } header: {
                HStack {
                    Text("Models & Voice")
                    Spacer()
                    Button(isFetchingModels ? "Loading…" : "Load Account Models") {
                        fetchModelsAction()
                    }
                    .controlSize(.mini)
                    .disabled(isFetchingModels)
                }
            }

            Section {
                HStack {
                    Label("Session Requests", systemImage: "arrow.up.arrow.down")
                    Spacer()
                    Text("\(coordinator.sessionRequestCount)")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Label("Tokens (In / Out)", systemImage: "number")
                    Spacer()
                    Text("\(coordinator.sessionPromptTokens) / \(coordinator.sessionOutputTokens)")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Label("Last Latency", systemImage: "speedometer")
                    Spacer()
                    Text(coordinator.lastResponseLatencyMs > 0 ? "\(coordinator.lastResponseLatencyMs) ms" : "—")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Session Usage")
                    Spacer()
                    Button("Reset") {
                        coordinator.resetSessionUsage()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .disabled(coordinator.sessionRequestCount == 0)
                }
            } footer: {
                Text("Tracks usage reported by Gemini during the current app session.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 3: Memory & Workflows

    private var memoryTab: some View {
        Form {
            Section {
                Toggle("Enable Private Local Memory", isOn: $coordinator.settings.enableLocalMemory)

                HStack(spacing: 6) {
                    TextField("Remember a preference or fact…", text: $newMemoryDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { addMemoryAction() }

                    Picker("", selection: $newMemoryCategory) {
                        Text("Preference").tag("preference")
                        Text("Fact").tag("fact")
                        Text("Contact").tag("contact")
                        Text("Context").tag("context")
                    }
                    .labelsHidden()
                    .frame(width: 96)

                    Button("Add") {
                        addMemoryAction()
                    }
                    .controlSize(.small)
                    .disabled(newMemoryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if coordinator.memoryStore.memories.isEmpty {
                    Text("No saved memories yet. Tell Kite \"remember that…\" anytime or add one above.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(coordinator.memoryStore.memories) { item in
                        HStack(spacing: 8) {
                            Text(item.category.capitalized)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                            Text(item.content)
                                .font(.callout)
                                .lineLimit(2)
                            Spacer()
                            Button {
                                coordinator.memoryStore.deleteMemory(id: item.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Local Memory")
                    Spacer()
                    if !coordinator.memoryStore.memories.isEmpty {
                        Button("Clear All", role: .destructive) {
                            coordinator.memoryStore.clearAllMemories()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            } footer: {
                Text("Stored privately on this Mac in Application Support (0600 permissions).")
            }

            Section {
                if showNewWorkflowForm {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            TextField("Name (e.g. Morning Brief)", text: $newWorkflowName)
                                .textFieldStyle(.roundedBorder)
                            TextField("Trigger (e.g. morning)", text: $newWorkflowTrigger)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 130)
                            Picker("", selection: $newWorkflowMode) {
                                Text("Auto").tag(KiteMode.auto)
                                Text("Highlight").tag(KiteMode.guide)
                                Text("Automate").tag(KiteMode.computerUse)
                            }
                            .labelsHidden()
                            .frame(width: 88)

                            Picker("", selection: $newWorkflowHotkey) {
                                Text("No Key").tag(0)
                                ForEach(1...9, id: \.self) { digit in
                                    Text("⌥\(digit)").tag(digit)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 72)
                        }
                        HStack(spacing: 6) {
                            TextField("Instructions (use {input} for extra text)", text: $newWorkflowInstructions)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addWorkflowAction() }
                            Button("Save") {
                                addWorkflowAction()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(
                                newWorkflowName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                newWorkflowInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }

                ForEach(coordinator.memoryStore.workflows) { wf in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(wf.name)
                                    .font(.subheadline.weight(.medium))
                                Text("/\(wf.trigger)")
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.blue.opacity(0.12)))
                            }
                            Text(wf.instructions)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Menu {
                            Button("No Hotkey") {
                                coordinator.memoryStore.setWorkflowHotkey(id: wf.id, digit: nil)
                            }
                            Divider()
                            ForEach(1...9, id: \.self) { digit in
                                Button("⌥\(digit)") {
                                    coordinator.memoryStore.setWorkflowHotkey(id: wf.id, digit: digit)
                                }
                            }
                        } label: {
                            Text(wf.hotkeyDigit.map { "⌥\($0)" } ?? "Key")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        }
                        .controlSize(.small)
                        .frame(width: 54)

                        Button("Run") {
                            coordinator.runWorkflow(wf)
                        }
                        .controlSize(.small)
                        Button {
                            coordinator.memoryStore.deleteWorkflow(id: wf.id)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                HStack {
                    Text("Saved Workflows")
                    Spacer()
                    Button(showNewWorkflowForm ? "Done" : "+ New Workflow") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showNewWorkflowForm.toggle()
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                }
            } footer: {
                Text("Type /trigger in the Top-Notch bar or launch from the menu bar.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 4: Shortcuts & App Auto-Modes

    private var shortcutsTab: some View {
        Form {
            Section {
                ShortcutRecorderRow(
                    title: "Summon / Hide Notch",
                    binding: $coordinator.settings.hotkeys.summon
                )
                ShortcutRecorderRow(
                    title: "Voice Dictation",
                    binding: $coordinator.settings.hotkeys.dictate
                )
                ShortcutRecorderRow(
                    title: "Select Screen Area",
                    binding: $coordinator.settings.hotkeys.regionSelect
                )
                ShortcutRecorderRow(
                    title: "Emergency Kill Switch",
                    binding: $coordinator.settings.hotkeys.emergencyAbort
                )
            } header: {
                HStack {
                    Text("Global Shortcuts")
                    Spacer()
                    Button("Reset Defaults") {
                        coordinator.settings.hotkeys = AppHotkeySettings()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                }
            } footer: {
                Text("Click a shortcut and press a modifier (⌘, ⌥, ⇧, ⌃) plus any key. Press Esc to cancel.")
            }

            Section {
                if showNewRuleForm {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("App name or bundle ID (e.g. Xcode, Safari, Mail)", text: $newRuleAppMatch)
                                .textFieldStyle(.roundedBorder)
                            if !coordinator.activeTargetAppName.isEmpty {
                                Button("Use \(coordinator.activeTargetAppName)") {
                                    newRuleAppMatch = coordinator.activeTargetAppName
                                }
                                .controlSize(.small)
                            }
                        }
                        Picker("Mode", selection: $newRuleMode) {
                            ForEach(KiteMode.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        TextField("Custom instructions (optional)", text: $newRuleInstructions)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Spacer()
                            Button("Add Rule") {
                                addAppModeRuleAction()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(newRuleAppMatch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if coordinator.settings.appModeRules.isEmpty && !showNewRuleForm {
                    Text("No app-specific rules yet. Add one to auto-switch Kite's mode when focusing Xcode, Mail, Safari, or any app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach($coordinator.settings.appModeRules) { $rule in
                    HStack(spacing: 10) {
                        Toggle("", isOn: $rule.isEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(rule.appMatch)
                                    .font(.subheadline.weight(.medium))
                                Text(rule.preferredMode.rawValue)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.blue.opacity(0.12)))
                            }
                            if !rule.customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(rule.customInstructions)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Button {
                            coordinator.settings.appModeRules.removeAll { $0.id == rule.id }
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                HStack {
                    Text("App-Specific Auto-Modes")
                    Spacer()
                    Button(showNewRuleForm ? "Done" : "+ New Rule") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showNewRuleForm.toggle()
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                }
            } footer: {
                Text("Kite automatically switches modes and applies custom instructions when you focus a matching app.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 5: Privacy & Permissions

    private var privacyTab: some View {
        Form {
            Section {
                permissionRow(
                    icon: "rectangle.dashed.badge.record",
                    color: .blue,
                    title: "Screen Recording",
                    detail: "See your active window or lassoed selection",
                    granted: coordinator.hasScreenPermission,
                    buttonTitle: "Open Settings"
                ) {
                    openPrivacyPane("Privacy_ScreenCapture")
                }

                permissionRow(
                    icon: "cursorarrow.click.2",
                    color: .purple,
                    title: "Accessibility",
                    detail: "Inspect UI controls under cursor & automate actions",
                    granted: coordinator.hasAccessibilityPermission,
                    buttonTitle: "Open Settings"
                ) {
                    openPrivacyPane("Privacy_Accessibility")
                }

                permissionRow(
                    icon: "mic.fill",
                    color: .red,
                    title: "Microphone",
                    detail: "Voice dictation (⌥D) and Gemini Live Voice",
                    granted: coordinator.hasMicrophonePermission,
                    buttonTitle: "Grant"
                ) {
                    let status = LiveAudioEngine.microphoneAuthorizationStatus()
                    if status == .denied || status == .restricted {
                        openPrivacyPane("Privacy_Microphone")
                    } else {
                        Task {
                            let ok = await LiveAudioEngine.requestMicrophonePermission()
                            coordinator.refreshPermissions()
                            if !ok { openPrivacyPane("Privacy_Microphone") }
                        }
                    }
                }

                permissionRow(
                    icon: "waveform",
                    color: .green,
                    title: "Speech Recognition",
                    detail: "Transcribe dictated prompts directly into the notch bar",
                    granted: coordinator.hasSpeechPermission,
                    buttonTitle: "Grant"
                ) {
                    let status = DictationEngine.authorizationStatus()
                    if status == .denied || status == .restricted {
                        openPrivacyPane("Privacy_SpeechRecognition")
                    } else {
                        Task {
                            let ok = await DictationEngine.requestSpeechPermission()
                            coordinator.refreshPermissions()
                            if !ok { openPrivacyPane("Privacy_SpeechRecognition") }
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button("Refresh Status") {
                        coordinator.refreshPermissions()
                    }
                    .controlSize(.small)

                    Button("Reveal Kite.app") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .controlSize(.small)

                    Spacer()

                    if let onRelaunchApp {
                        Button("Relaunch App") {
                            saveKeyIfDraftNonEmpty()
                            onRelaunchApp()
                        }
                        .controlSize(.small)
                    }
                }
            } header: {
                Text("macOS Permissions")
            } footer: {
                Text("Bundle ID: \(Bundle.main.bundleIdentifier ?? "com.kiteapp.mac") · Relaunch after toggling Screen Recording.")
            }

            Section {
                Toggle("Confirm before sensitive actions (Pay, Delete, Send, Passwords)", isOn: $coordinator.settings.requireConfirmationForSensitiveActions)
                Toggle("Black out password managers from screenshots", isOn: $coordinator.settings.blackoutSensitiveApps)
            } header: {
                Text("Safety Guardrails")
            } footer: {
                Text("Shortcuts: \(coordinator.settings.hotkeys.summon.displayString) Notch · \(coordinator.settings.hotkeys.dictate.displayString) Dictate · \(coordinator.settings.hotkeys.regionSelect.displayString) Select Area · \(coordinator.settings.hotkeys.emergencyAbort.displayString) Kill Switch")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack {
            HStack(spacing: 6) {
                Circle()
                    .fill(canLaunch ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(canLaunch ? "Ready · Press \(coordinator.settings.hotkeys.summon.displayString) anytime" : "Add your Gemini API key in Gemini tab")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                saveKeyIfDraftNonEmpty()
                onContinueToKite?()
            } label: {
                Label("Start Kite", systemImage: "sparkles")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(!canLaunch)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Helper Views & Actions

    private func permissionRow(
        icon: String,
        color: Color,
        title: String,
        detail: String,
        granted: Bool,
        buttonTitle: String,
        request: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(color.opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Button(buttonTitle, action: request)
                    .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var updateStatusLabel: some View {
        switch coordinator.updateStatus {
        case .idle:
            Text("Strictly Google Gemini APIs · Zero external dependencies")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .checking:
            Text("Checking GitHub Releases…")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .upToDate(let current):
            Label("Up to date (v\(current))", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .updateAvailable(let info):
            Label("Update available: \(info.tagName)", systemImage: "arrow.down.circle.fill")
                .font(.caption)
                .foregroundStyle(.blue)
        case .failed(let msg):
            Label(msg, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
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
                statusBanner = "Loaded \(models.actionModels.count) Vision & \(models.liveModels.count) Live models."
            } catch {
                statusIsError = true
                statusBanner = error.localizedDescription
            }
            isFetchingModels = false
        }
    }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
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
            preferredMode: newWorkflowMode,
            hotkeyDigit: newWorkflowHotkey == 0 ? nil : newWorkflowHotkey
        )
        newWorkflowName = ""
        newWorkflowTrigger = ""
        newWorkflowInstructions = ""
        newWorkflowHotkey = 0
        showNewWorkflowForm = false
    }

    private func addAppModeRuleAction() {
        let match = newRuleAppMatch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !match.isEmpty else { return }
        let rule = AppModeRule(
            appMatch: match,
            preferredMode: newRuleMode,
            customInstructions: newRuleInstructions.trimmingCharacters(in: .whitespacesAndNewlines),
            isEnabled: true
        )
        coordinator.settings.appModeRules.append(rule)
        newRuleAppMatch = ""
        newRuleInstructions = ""
        showNewRuleForm = false
    }
}

// MARK: - Native Global Shortcut Recorder Row

private struct ShortcutRecorderRow: View {
    let title: String
    @Binding var binding: HotkeyBinding

    @State private var isRecording = false
    @State private var keyMonitor: Any?

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer()
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(isRecording ? "Press keys…" : binding.displayString)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .frame(minWidth: 96)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isRecording ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(isRecording ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.22), lineWidth: 0.75)
                            )
                    )
            }
            .buttonStyle(.plain)
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = HotkeyBinding.carbonModifiers(from: event.modifierFlags)
            if event.keyCode == 53 && mods == 0 {
                stopRecording()
                return nil
            }
            if mods != 0 {
                binding = HotkeyBinding(keyCode: UInt32(event.keyCode), modifiers: mods)
                stopRecording()
                return nil
            }
            return event
        }
    }

    private func stopRecording() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        isRecording = false
    }
}
