import AppKit
import SwiftUI
import Combine

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public let coordinator = KiteCoordinator()
    private var statusItem: NSStatusItem?
    private var summonMenuItem: NSMenuItem?
    private var dictateMenuItem: NSMenuItem?
    private var regionMenuItem: NSMenuItem?
    private var abortMenuItem: NSMenuItem?
    private var workflowsSubmenu: NSMenu?
    private var overlayController: OverlayWindowController?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private let hotkeyManager = GlobalHotkeyManager()
    private var cancellables = Set<AnyCancellable>()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure only a single instance runs so hotkeys and permission dialogs never conflict
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let existing = others.first {
                existing.activate(options: [.activateAllWindows])
                NSApp.terminate(nil)
                return
            }
        }

        // Menu bar accessory app (no Dock icon clutter unless Settings is open)
        NSApp.setActivationPolicy(.accessory)

        setupMainMenu()
        setupMenuBar()
        setupOverlay()
        setupHotkeys()
        bindCoordinator()

        overlayController?.setStarVisible(coordinator.isStarVisible)
        overlayController?.setLauncherVisible(coordinator.settings.showFloatingLauncherButton)

        // If no Google credentials are configured yet, guide the user with first-run Onboarding (or Settings)
        if !coordinator.authManager.hasValidConfiguration(for: coordinator.settings) {
            if !coordinator.settings.hasCompletedOnboarding {
                openOnboarding()
            } else {
                openSettings()
            }
        } else {
            if !coordinator.settings.hasCompletedOnboarding {
                coordinator.settings.hasCompletedOnboarding = true
            }
            // Start cleanly tucked in the top notch (hover the notch or press ⌥Space to open chat)
            coordinator.state = .summoned
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.unregister()
        coordinator.dismiss()
    }

    // MARK: - Main Menu (enables Cmd+C/V/X/A/Z in Settings & floating HUD text fields)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Kite", action: #selector(quitApp), keyEquivalent: "q")
        for item in appMenu.items { item.target = self }
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Menu Bar

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.makeMenuBarSparkleIcon()
            button.image?.isTemplate = true
            button.toolTip = "Kite (\(coordinator.settings.hotkeys.summon.displayString))"
        }

        let menu = NSMenu()
        let summonItem = NSMenuItem(title: "", action: #selector(toggleSummon), keyEquivalent: "")
        let dictateItem = NSMenuItem(title: "", action: #selector(toggleDictation), keyEquivalent: "")
        let regionItem = NSMenuItem(title: "", action: #selector(selectRegion), keyEquivalent: "")
        let abortItem = NSMenuItem(title: "", action: #selector(emergencyStop), keyEquivalent: "")
        self.summonMenuItem = summonItem
        self.dictateMenuItem = dictateItem
        self.regionMenuItem = regionItem
        self.abortMenuItem = abortItem

        menu.addItem(summonItem)
        menu.addItem(withTitle: "Show / Hide Cursor Star", action: #selector(toggleStarVisibility), keyEquivalent: "")
        menu.addItem(dictateItem)
        menu.addItem(regionItem)
        menu.addItem(withTitle: "Toggle Gemini Live Voice", action: #selector(toggleLiveVoice), keyEquivalent: "")

        let workflowsItem = NSMenuItem(title: "Run Workflow", action: nil, keyEquivalent: "")
        let wfMenu = NSMenu(title: "Run Workflow")
        workflowsItem.submenu = wfMenu
        menu.addItem(workflowsItem)
        self.workflowsSubmenu = wfMenu
        rebuildWorkflowsMenu()

        menu.addItem(withTitle: "Demo Kite Glide Animation", action: #selector(demoAnimation), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Clear On-Screen Annotations", action: #selector(clearAnnotations), keyEquivalent: "")
        menu.addItem(abortItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings & Permissions…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Welcome Guide…", action: #selector(openOnboarding), keyEquivalent: "")
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdatesMenuAction), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Kite", action: #selector(quitApp), keyEquivalent: "q")

        for menuItem in menu.items {
            menuItem.target = self
        }
        item.menu = menu
        self.statusItem = item
        updateMenuBarHotkeyLabels(coordinator.settings.hotkeys)
    }

    private func updateMenuBarHotkeyLabels(_ hotkeys: AppHotkeySettings) {
        statusItem?.button?.toolTip = "Kite (\(hotkeys.summon.displayString))"
        summonMenuItem?.title = "Show / Hide Notch Prompt (\(hotkeys.summon.displayString))"
        dictateMenuItem?.title = "Dictate Question (\(hotkeys.dictate.displayString))"
        regionMenuItem?.title = "Select Screen Region to Ask (\(hotkeys.regionSelect.displayString))"
        abortMenuItem?.title = "Emergency Stop (\(hotkeys.emergencyAbort.displayString))"
    }

    private func setupOverlay() {
        overlayController = OverlayWindowController(
            coordinator: coordinator,
            onOpenSettings: { [weak self] in
                self?.openSettings()
            }
        )
    }

    private func setupHotkeys() {
        hotkeyManager.onSummonToggle = { [weak self] in
            self?.coordinator.toggleSummon()
        }
        hotkeyManager.onEmergencyAbort = { [weak self] in
            self?.coordinator.emergencyStop()
        }
        hotkeyManager.onRegionSelect = { [weak self] in
            self?.coordinator.beginRegionSelect()
        }
        hotkeyManager.onDictateToggle = { [weak self] in
            self?.coordinator.toggleDictation()
        }
        hotkeyManager.onWorkflowHotkey = { [weak self] digit in
            guard let self, let wf = self.coordinator.memoryStore.workflow(forHotkeyDigit: digit) else { return }
            self.coordinator.runWorkflow(wf)
        }
        hotkeyManager.register(bindings: coordinator.settings.hotkeys)
        hotkeyManager.registerWorkflowHotkeys(coordinator.memoryStore.workflows.compactMap(\.hotkeyDigit))
    }

    private func bindCoordinator() {
        coordinator.$isStarVisible
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] visible in
                self?.overlayController?.setStarVisible(visible)
            }
            .store(in: &cancellables)

        coordinator.$notchPresentation
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] presentation in
                self?.overlayController?.setNotchPresentation(presentation)
            }
            .store(in: &cancellables)

        coordinator.$isSelectingRegion
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] selecting in
                self?.overlayController?.setRegionSelectActive(selecting)
            }
            .store(in: &cancellables)

        coordinator.$settings
            .map(\.showFloatingLauncherButton)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] visible in
                self?.overlayController?.setLauncherVisible(visible)
            }
            .store(in: &cancellables)

        coordinator.$settings
            .map(\.notchSize)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.overlayController?.repositionHUDForSettingsChange()
            }
            .store(in: &cancellables)

        coordinator.$settings
            .map(\.hotkeys)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] bindings in
                self?.hotkeyManager.updateBindings(bindings)
                self?.updateMenuBarHotkeyLabels(bindings)
            }
            .store(in: &cancellables)

        // Sync tiny starWindow vs expanded bubble, compact live notch wings & on-demand full-screen overlay
        let syncTriggers: [AnyPublisher<Void, Never>] = [
            coordinator.$state.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$cursorBubbleText.map(\.isEmpty).removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.$annotations.map(\.isEmpty).removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.$isDictating.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.$isSpeakingReply.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.$isGuidedTourActive.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.$isLiveSessionActive.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.$activeAutomationStep.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.$settings.map(\.showCursorSpeechBubble).removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.$settings.map(\.enableLiveNotchActivity).removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.mediaService.$snapshot.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.focusTimer.$remainingSeconds.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            coordinator.focusTimer.$isRunning.removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(syncTriggers)
        .receive(on: RunLoop.main)
        .sink { [weak self] in
            self?.overlayController?.syncDynamicWindows()
        }
        .store(in: &cancellables)

        coordinator.memoryStore.$workflows
            .receive(on: RunLoop.main)
            .sink { [weak self] workflows in
                self?.rebuildWorkflowsMenu()
                self?.hotkeyManager.registerWorkflowHotkeys(workflows.compactMap(\.hotkeyDigit))
            }
            .store(in: &cancellables)
    }

    private func rebuildWorkflowsMenu() {
        guard let wfMenu = workflowsSubmenu else { return }
        wfMenu.removeAllItems()
        let workflows = coordinator.memoryStore.workflows
        if workflows.isEmpty {
            let empty = NSMenuItem(title: "No saved workflows", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            wfMenu.addItem(empty)
            return
        }
        for wf in workflows {
            let hkSuffix = wf.hotkeyDigit.map { " · ⌥\($0)" } ?? ""
            let item = NSMenuItem(
                title: "\(wf.name)  (/\((wf.trigger))\(hkSuffix))",
                action: #selector(runMenuWorkflow(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = wf.id
            wfMenu.addItem(item)
        }
    }

    @objc private func runMenuWorkflow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let wf = coordinator.memoryStore.workflows.first(where: { $0.id == id }) else { return }
        coordinator.runWorkflow(wf)
    }

    // MARK: - Actions

    @objc private func toggleSummon() {
        coordinator.toggleSummon()
    }

    @objc private func toggleStarVisibility() {
        coordinator.toggleStarVisibility()
    }

    @objc private func selectRegion() {
        coordinator.beginRegionSelect()
    }

    @objc private func toggleDictation() {
        coordinator.toggleDictation()
    }

    @objc private func toggleLiveVoice() {
        if !coordinator.isSummoned {
            coordinator.summon()
        }
        coordinator.toggleLiveSession()
    }

    @objc private func demoAnimation() {
        if !coordinator.isSummoned {
            coordinator.summon()
        }
        Task {
            coordinator.state = .acting(intent: "Gliding to target…")
            await coordinator.glideCompanion(to: NormalizedPoint(x: 320, y: 280), duration: 0.45)
            coordinator.spawnClickRipple(at: NormalizedPoint(x: 320, y: 280))
            coordinator.annotations.append(
                OverlayAnnotation(
                    kind: .box,
                    rect: NormalizedRect(x: 260, y: 245, width: 120, height: 70),
                    label: "Gemini Sparkle Callout"
                )
            )
            try? await Task.sleep(nanoseconds: 700_000_000)
            coordinator.annotations.append(
                OverlayAnnotation(
                    kind: .arrow,
                    startPoint: NormalizedPoint(x: 560, y: 380),
                    endPoint: NormalizedPoint(x: 390, y: 290),
                    label: "Look here!"
                )
            )
            await coordinator.glideCompanion(to: NormalizedPoint(x: 590, y: 370), duration: 0.4)
            coordinator.state = .guiding("Kite demo ready! Press ⌥Space anytime.")
        }
    }

    @objc private func clearAnnotations() {
        coordinator.clearAnnotations()
    }

    @objc private func emergencyStop() {
        coordinator.emergencyStop()
    }

    @objc public func openOnboarding() {
        if onboardingWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 540, height: 500),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            win.title = "Welcome to Kite"
            win.center()
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(
                rootView: OnboardingView(
                    coordinator: coordinator,
                    onComplete: { [weak self] in
                        self?.onboardingWindow?.orderOut(nil)
                        self?.coordinator.summon()
                    },
                    onOpenFullSettings: { [weak self] in
                        self?.onboardingWindow?.orderOut(nil)
                        self?.openSettings()
                    }
                )
            )
            self.onboardingWindow = win
        }
        coordinator.refreshPermissions()
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func checkForUpdatesMenuAction() {
        openSettings()
        Task {
            await coordinator.checkForUpdates()
        }
    }

    @objc public func openSettings() {
        if settingsWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Kite Settings"
            win.toolbarStyle = .preference
            win.titlebarSeparatorStyle = .none
            win.center()
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(
                rootView: SettingsView(
                    coordinator: coordinator,
                    onContinueToKite: { [weak self] in
                        self?.settingsWindow?.orderOut(nil)
                        self?.coordinator.summon()
                    },
                    onRelaunchApp: { [weak self] in
                        self?.relaunchApp()
                    },
                    onOpenOnboarding: { [weak self] in
                        self?.settingsWindow?.orderOut(nil)
                        self?.openOnboarding()
                    }
                )
            )
            self.settingsWindow = win
        }

        coordinator.refreshPermissions()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func relaunchApp() {
        let bundlePath = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.4; open -n \"$1\"", "_", bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Official 4-Point Google Gemini Menu Bar Icon (Cubic Bezier)

    private static func makeMenuBarSparkleIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let cx = rect.midX
            let cy = rect.midY
            let r: CGFloat = 7.0
            let h: CGFloat = r * 0.50

            let path = NSBezierPath()
            path.move(to: NSPoint(x: cx, y: cy + r))
            path.curve(to: NSPoint(x: cx + r, y: cy), controlPoint1: NSPoint(x: cx, y: cy + h), controlPoint2: NSPoint(x: cx + h, y: cy))
            path.curve(to: NSPoint(x: cx, y: cy - r), controlPoint1: NSPoint(x: cx + h, y: cy), controlPoint2: NSPoint(x: cx, y: cy - h))
            path.curve(to: NSPoint(x: cx - r, y: cy), controlPoint1: NSPoint(x: cx, y: cy - h), controlPoint2: NSPoint(x: cx - h, y: cy))
            path.curve(to: NSPoint(x: cx, y: cy + r), controlPoint1: NSPoint(x: cx - h, y: cy), controlPoint2: NSPoint(x: cx, y: cy + h))
            path.close()
            path.lineJoinStyle = .round
            path.lineWidth = 1.2
            NSColor.labelColor.setFill()
            NSColor.labelColor.setStroke()
            path.fill()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
