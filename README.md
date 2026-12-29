# Kite for macOS

[![macOS CI](https://github.com/FVTVLIX/Kite/actions/workflows/ci.yml/badge.svg)](https://github.com/FVTVLIX/Kite/actions/workflows/ci.yml)

> [!WARNING]
> **Work in Progress (Early Alpha Preview — `v0.4.0-alpha`)**
> Kite is under active development. Features, animations, keyboard shortcuts, and internal APIs are still evolving, and you may encounter rough edges. Early testing, bug reports, and feedback are very welcome!

A pure **Swift / SwiftUI** native macOS cursor companion and desktop action pilot — powered by **Google Gemini APIs**.

Kite brings two ideas together in one lightweight native Mac app (**zero Python, zero Electron, zero third-party dependencies**):
1. **Cursor-Attached Visual Companion** — an always-visible 4-color Kite Star right next to your pointer with a real-time streaming response bubble, a Top-Notch prompt capsule, voice dictation (`⌥D`), drag-to-select screen regions (`⌥S`), and single-focus cursor highlighting.
2. **Autonomous Desktop Action Pilot** — pixel-accurate macOS Accessibility UI grounding (`click_element`), native macOS app integrations (Notes, Reminders, Calendar, Mail drafts, Finder, Shortcuts), in-place text writing/rewriting, two-way Live Voice + screen streaming, and built-in privacy & safety guardrails.

---

## Table of Contents

- [What Kite Does Right Now](#what-kite-does-right-now)
- [Keyboard Shortcuts & Controls](#keyboard-shortcuts--controls)
- [Installation & Public Preview Setup](#installation--public-preview-setup)
- [First-Time Configuration & macOS Permissions](#first-time-configuration--macos-permissions)
- [Roadmap](#roadmap)
- [Architecture](#architecture)
- [Building & Packaging for Public Distribution](#building--packaging-for-public-distribution)
- [Known Limitations (WIP)](#known-limitations-wip)
- [Privacy, Security & Disclaimer](#privacy-security--disclaimer)
- [License](#license)

---

## What Kite Does Right Now

### 1. Cursor-Attached Visual Companion
- **Always-Visible Cursor Kite Star (Zero-Lag Native Tracking)**: A subtle, soft-tipped `24pt` 4-color Kite Star lives in its own lightweight `48×48` hardware-accelerated floating window driven directly by macOS mouse events (zero SwiftUI redraws during movement, zero full-screen WindowServer overdraw over browsers, and seamless multi-monitor support). It stays completely stationary while idle and animates (spins, glimmers, and shuffles colors) only when Kite is thinking, listening, or acting.
- **Compact HeyClicky-Style Cursor Bubble & Fluid Hover-Tour**: Responses stream word-by-word (`streamGenerateContent?alt=sse`) inside a sleek `11.5pt` luminous color-shifting bubble right next to the Kite Star. For screen overviews (`guided_tour`), the Kite Star glides fluidly across 2–4 key areas with a protected hover hold, breathing contrast-halo highlights (`box_2d` grounded), and a smooth live-tracking return glide back to your cursor.
- **Pop-Out iOS-Style Notch Chat & Smart Quick Chips**: Drops smoothly from the top notch with a slow-flowing 4-color perimeter glow and 3 app-aware 1-tap quick chips (tailored to Browsers, IDEs/Terminals, Comms, or selected regions). Once you start a conversation, it pops out into an elevated iOS Messages-style chat popover (bubbles on top, typing indicator, bottom composer, and persistent clickable tour/walkthrough slides you can replay anytime).
- **Live Voice Dictation (`⌥D`)**: Dictate questions or commands directly into the prompt bar using macOS Speech Recognition, with automatic submit after a brief silence.
- **Drag-to-Select Screen Region (`⌥S`)**: Lasso any chart, button, paragraph, or UI element to ask Kite specifically about that region.
- **Single-Focus Ask & Highlight + Interactive Visual Walkthroughs**: Understands what is directly under your pointer (using system-wide cursor hit-testing) and highlights a single focused area without clutter. Ask *"walk me through…"* or *"show me step by step…"* to step through complex apps one highlighted control and directional arrow at a time (`Prev` / `Next` / `Done`).
- **Browser Context & Multi-Display Awareness**: Automatically reads the active tab URL in Safari, Chrome, Arc, Brave, Edge, Firefox, Dia, and Orion (sanitizing sensitive query tokens like `token`, `code`, and `key`), adapts the Top-Notch HUD between built-in notched MacBook displays and external flat monitors, and tracks the Kite Star seamlessly across all displays.

### 2. Autonomous Desktop Action Pilot
- **Smart Auto Mode (Default)**: Automatically decides whether to answer in the cursor bubble, highlight an item on screen, or execute desktop actions — or switch explicitly between **Smart Auto**, **Ask & Highlight**, **Automate**, and **Live Voice**.
- **Accessibility UI Tree Grounding (`click_element`)**: Walks the frontmost app's macOS Accessibility (`AXUIElement`) tree (bounded for speed) and maps interactive controls so Kite can click buttons, tabs, and fields accurately by element ID, in addition to native `CGEvent` click, double-click, right-click, drag, scroll, typing, and keyboard shortcuts.
- **In-Place Writing & Rewriting**: Reads selected text via Accessibility (`kAXSelectedTextAttribute`) and inserts or rewrites text right where your cursor is while preserving your previous clipboard contents (`insert_text`, `copy_to_clipboard`).
- **Native macOS App & System Integrations**:
  - **Apple Notes**: Create formatted notes (`create_note`).
  - **Apple Reminders**: Add reminders with optional due dates and notes (`create_reminder`).
  - **Apple Calendar**: Schedule calendar events (`create_calendar_event`).
  - **Apple Mail & Messages Drafts**: Compose email drafts (`draft_email`) and Apple Messages drafts (`draft_message`) — opens compose windows for your review and **never auto-sends**.
  - **Spotify & Apple Music (`control_media`)**: Play, pause, skip, or check what's playing.
  - **Browser Tab Control (`browser_tabs`)**: Inspect open tabs (with sanitized URLs), open new tabs, or close tabs in Safari, Chrome, Arc, Brave, and Edge.
  - **Finder & Apple Shortcuts**: Reveal files/folders (`reveal_in_finder`), run Shortcuts (`run_shortcut`), launch apps (`open_app`), and open URLs (`open_url`).
- **Post-Action Visual Verification**: Computes a fast 64-bit perceptual fingerprint after GUI clicks/shortcuts to detect unchanged screens and self-correct multi-step runs automatically.
- **Multi-Step Autopilot Controls (Pause / Resume / Step-Through)**: During multi-step autonomous runs, an inline control bar beneath the notch capsule displays live step progress (`Step X/N`) with **Pause**, **Resume**, **Step** (run exactly 1 action and re-pause), and **Stop** (`⌥Esc`).
- **Two-Way Gemini Live Voice + Screen**: Real-time WebSocket (`BidiGenerateContent`) voice sessions with 16kHz mic capture, 24kHz audio playback, barge-in interruption, and automatic Live-capable model discovery.
- **Persistent Local Memory & Custom Saved Workflows**:
  - Tell Kite *"remember that my standup is at 9:30 AM"* or *"prefer concise bullet points"* (`save_memory` / `forget_memory`) — stored privately on your Mac in `0600` JSON (`~/Library/Application Support/Kite/memory_and_workflows.json`).
  - Save reusable workflows (`save_workflow`) or edit them in Settings, then trigger them anytime by typing `/trigger` (e.g., `/polish`, `/save note`, `/action items`, or `/morning`) in the Top-Notch prompt bar or via the menu bar / `···` menu.

### 3. Privacy & Safety Guardrails
- **Password-Manager Blackout**: Automatically detects and redacts password managers (1Password, Bitwarden, Apple Passwords, Keychain Access, Dashlane, KeePassXC) from screen captures.
- **Interactive Safety Gate**: Requires your explicit approval before executing sensitive or destructive actions (such as `Pay`, `Purchase`, `Delete`, `Send`, or typing into password fields).
- **Human Takeover & Instant Kill Switch**: Moving your mouse during automation pauses execution immediately, and pressing **`⌥Esc`** aborts any active run on the spot.
- **Direct-to-Google Architecture**: No intermediary backend servers, no analytics, and no telemetry. Kite talks directly from your Mac to Google's Gemini APIs using your own credentials.
- **Native 4-Tab macOS Settings, Launch at Login & Per-Workflow Hotkeys**:
  - Clean macOS Sequoia `.formStyle(.grouped)` rounded bubble Settings organized across **General**, **Gemini**, **Memory**, and **Privacy** tabs.
  - Native **Launch Kite at Login** (`SMAppService`), **3-step Welcome Guide**, **GitHub Releases Update Checker**, **Star Size & Bubble Speed sliders**, and global **`⌥1`–`⌥9`** hotkeys for any saved workflow.

---

## Keyboard Shortcuts & Controls

| Shortcut / Gesture | Action |
| :--- | :--- |
| **`⌥Space`** | Show / hide the Top-Notch prompt capsule |
| **`⌥D`** | Start / stop live voice dictation directly into the prompt bar |
| **`⌥S`** | Drag-select a screen area to ask Kite about |
| **`⌥1` – `⌥9`** | Run any custom saved workflow bound to that shortcut in Settings → Memory |
| **`Esc`** | Dismiss active bubble/highlight (press again to hide the notch bar; cursor Kite Star stays visible) |
| **`⌥Esc`** | Emergency kill switch — immediately stops active automation or voice sessions |
| **Hover top notch** | Smoothly peek the Kite notch lip (click or linger to expand into chat) |
| **Wiggle cursor** | Optional: enable in Settings → General to summon by wiggling your cursor |
| **Menu bar Kite Star** | Quick access to Settings, Live Voice toggle, cursor visibility, and Quit |

---

## Installation & Public Preview Setup

### Requirements
- **macOS 15.0 (Sequoia) or newer** (Apple Silicon & Intel)
- A **Google AI Studio Gemini API Key** ([get one here](https://aistudio.google.com/apikey)) **or** a **Google Cloud / Vertex AI** project authenticated via `gcloud auth application-default login`

### Option A: Download Pre-Built App (Recommended for Testing)
1. Go to the [**GitHub Releases**](https://github.com/FVTVLIX/Kite/releases) page and download the latest `Kite-v*-macos.dmg` (or `.zip`).
2. Open the `.dmg` and drag **Kite.app** into your **Applications** folder.
3. Launch **Kite** from Applications (it lives in your menu bar — look for the 4-point Kite Star).

> [!NOTE]
> **First-Launch macOS Gatekeeper Notice (Alpha Builds)**
> Early WIP releases are code-signed with Hardened Runtime, though they may not yet be Apple-notarized. If macOS says Kite cannot be verified on first open:
> - **Control-click (Right-click)** `Kite.app` in Applications → **Open** → **Open**, **or**
> - Run in Terminal:
>   ```bash
>   xattr -dr com.apple.quarantine /Applications/Kite.app
>   ```

### Option B: Build from Source
Requires **Xcode 16+ / Swift 6+** on macOS 15+.

```bash
git clone https://github.com/FVTVLIX/Kite.git
cd Kite

# Run unit tests
swift test

# Build, generate AppIcon.icns, sign, and install to ~/Applications/Kite.app
./scripts/build-app.sh release

# Launch
open ~/Applications/Kite.app
```

> **Code Signing Tip (for persistent macOS permissions when building locally):**
> `scripts/build-app.sh` automatically detects an installed `Developer ID Application` or `Apple Development` certificate in your Keychain so macOS permissions survive rebuilds. You can also pass `CODESIGN_IDENTITY="Your Cert Name"` explicitly; if no certificate is present, it falls back to ad-hoc signing (`-`).

---

## First-Time Configuration & macOS Permissions

1. **Connect Gemini**:
   - Click the **Kite Star** in the macOS menu bar → **Settings**.
   - Paste your **Google AI Studio API Key** (or switch to **Vertex AI OAuth** and enter your GCP Project ID & region).
   - Click **Save Key**, **Test Connection**, and **Load My Account Models** to populate the models available on your account.
2. **Grant macOS Permissions** (in Kite Settings → Permissions):
   - **Screen Recording** — lets Kite see your active window or lassoed selection (required for visual answers & automation).
   - **Accessibility** — lets Kite inspect UI controls under your cursor (`AXUIElement`), read selected text, and perform clicks/typing when asked.
   - **Microphone** — required for Live Voice and Dictation (`⌥D`).
   - **Speech Recognition** — required for on-device/macOS voice dictation (`⌥D`).
   - **Automation (Apple Events)** — macOS will prompt the first time you ask Kite to create a Note, Reminder, Calendar event, or Mail draft.

---

## Roadmap

Kite is being built iteratively toward a full-featured visual cursor companion and trustworthy desktop pilot.

### Shipped in Current Preview
- [x] **Core Native macOS Shell** — Pure Swift/SwiftUI overlay, always-visible cursor Kite Star (zero-lag dedicated hardware window), Top-Notch prompt capsule with auto-hide, Google AI Studio & Vertex AI auth, password-manager blackout, and Safety Gate
- [x] **Milestone 1: Rich Accessibility UI Tree Grounding** — Bounded `AXUIElement` walker, system-wide cursor hit-testing, and pixel-accurate `click_element(id)`
- [x] **Milestone 2: Real-Time Token Streaming & Live Voice Polish** — Word-by-word SSE streaming into the auto-hiding cursor bubble + automatic Live Voice model discovery
- [x] **Milestone 3: Native macOS App & System Integrations** — Apple Notes, Reminders, Calendar, Mail drafts, Finder reveal, Apple Shortcuts, and clipboard-preserving in-place text insertion
- [x] **Milestone 4: Persistent Local Memory & Custom Saved Workflows** — Private local `0600` memory (*"remember this"* / *"forget…"*) + reusable `/trigger` custom workflows with Settings & menu integration
- [x] **Milestone 5: Deeper Visual Companion & Multi-Step Autonomy** — Interactive step-by-step visual walkthrough callouts & directional arrows (`show_walkthrough`), inline Pause / Resume / Step-Through controls for multi-step runs, active browser tab URL awareness (with token sanitization), and smart multi-display notch/monitor adaptation
- [x] **Milestone 6: Public Release Polish & Distribution** — Native 4-tab macOS Sequoia Settings, 3-step first-run onboarding wizard, Launch at Login (`SMAppService`), per-workflow `⌥1`–`⌥9` hotkeys, app-aware quick chips, pop-out iOS-style Notch Chat with clickable slides, post-action visual verification, Spotify/Music/Messages/Browser-tab tools, GitHub update checker, and green macOS 15 GitHub Actions CI

### Up Next
- [ ] **Future: Automated Notarization & Beta Stabilization**
  - Apple-notarized Universal `.dmg` releases in CI (zero Gatekeeper warnings on first open)
  - Automated UI reliability suite & beta polish toward `v1.0`

---

## Architecture

Kite is a single Swift Package (`KiteCore` library + `Kite` app executable + `KiteTests` test suite) with zero third-party packages:

```text
Sources/
├── KiteApp/
│   └── KiteApp.swift                 # App entrypoint
└── Kite/
    ├── App/
    │   ├── AppDelegate.swift         # Menu bar item, single-instance guard, Edit menu, Settings window
    │   └── KiteCoordinator.swift     # Central state machine, cursor star vs. notch HUD, SSE & Live orchestration
    ├── Auth/
    │   └── GoogleAuthManager.swift   # Keychain + 0600 fallback, Vertex AI OAuth, /v1beta/models discovery
    ├── Audio/
    │   ├── DictationEngine.swift     # SFSpeechRecognizer live dictation + silence auto-submit
    │   └── LiveAudioEngine.swift     # 16kHz PCM capture, 24kHz playback, barge-in handling
    ├── Capture/
    │   ├── AccessibilityTreeService.swift  # Bounded AXUIElement tree walker & cursor hit-testing
    │   ├── BrowserContextService.swift     # Safe active-tab URL reader with sensitive query sanitization
    │   └── ScreenContextService.swift      # ScreenCaptureKit capture, blackout shield, selected text
    ├── Gemini/
    │   ├── GeminiComputerUseAgent.swift    # Smart Auto, Guide, Automate, SSE streaming & tool schemas
    │   └── GeminiLiveClient.swift          # BidiGenerateContent WebSocket client
    ├── Input/
    │   ├── CursorCompanionEngine.swift     # Wiggle-to-summon detector & speech talk-back
    │   ├── DesktopInputExecutor.swift      # CGEvent executor, SafetyGate, mouse takeover detection
    │   ├── GlobalHotkeyManager.swift       # Carbon global hotkeys (⌥Space, ⌥D, ⌥S, ⌥Esc)
    │   └── MacOSIntegrationTools.swift     # Notes, Reminders, Calendar, Mail drafts, Finder, Shortcuts
    ├── Memory/
    │   └── MemoryAndWorkflowStore.swift    # Private 0600 local memory & /trigger workflow persistence
    ├── Models/
    │   └── Models.swift              # Core data models, settings, actions, annotations
    ├── UI/
    │   ├── KiteHUDPanel.swift        # Top-Notch prompt capsule, autopilot controls & walkthrough bar
    │   ├── OnboardingView.swift      # 3-step first-run guided setup wizard
    │   ├── OverlayWindowController.swift   # Dedicated zero-redraw star window, on-demand overlay & notch HUD
    │   ├── SettingsView.swift        # Auth, permissions, memory, workflows, customization & updates
    │   └── SparkleCompanionView.swift      # Cursor Kite Star, streaming cursor bubble, region lasso
    └── Updates/
        └── ReleaseUpdateChecker.swift      # Zero-dependency GitHub Releases update checker
Tests/
└── KiteTests/
    └── KiteTests.swift               # Unit tests (SSE parser, auth, SafetyGate, tools, settings)
scripts/
├── build-app.sh                      # Builds, signs (Hardened Runtime), and bundles Kite.app
├── generate-icon.swift               # Pure-Swift 1024x1024 AppIcon.icns generator
├── Kite.entitlements                 # Hardened Runtime entitlements (Audio Input + Apple Events)
└── package-release.sh                # Builds Universal .dmg, .zip, SHA256SUMS.txt (+ optional notarization)
```

---

## Building & Packaging for Public Distribution

To create clean release archives (Universal `arm64` + `x86_64` `.dmg`, `.zip`, and `SHA256SUMS.txt`) inside `dist/`:

```bash
# Build Universal release archives into ./dist/
./scripts/package-release.sh

# Optionally specify a version tag or signing identity
RELEASE_TAG="v0.4.0-alpha" CODESIGN_IDENTITY="Developer ID Application: ..." ./scripts/package-release.sh

# Optionally notarize & staple with an Apple notarytool keychain profile
NOTARY_PROFILE="kite-notary" ./scripts/package-release.sh
```

---

## Known Limitations (WIP)

- **Early Preview Stability**: Kite is under active development — expect UI refinements, occasional rough edges in multi-step automation, and breaking settings changes between alpha releases.
- **Bring Your Own API Key**: You must supply a Google AI Studio Gemini API key or a Vertex AI Google Cloud project. API usage is billed/quota'd against your own Google account.
- **macOS 15+ Only**: Uses modern macOS 15 SwiftUI and `ScreenCaptureKit` APIs.
- **Un-Notarized Alpha Binaries**: Until Apple notarization is automated in CI/CD, first-time users will see a Gatekeeper prompt on launch (see installation note above).
- **Accessibility Coverage**: Native AppKit/SwiftUI apps expose rich UI trees for `click_element`; some web/Electron apps or games expose fewer Accessibility nodes and fall back to coordinate-based vision clicks.

---

## Privacy, Security & Disclaimer

- **Zero Secrets in Repo**: No API keys, OAuth tokens, certificates, or personal credentials are stored in this repository.
- **Local Credential Storage**: API keys saved in Settings are stored in your **macOS Keychain** (`com.kiteapp.auth`), with an owner-only (`0600`) fallback at `~/Library/Application Support/Kite/gemini_api_key`, or read from the `GEMINI_API_KEY` environment variable. Vertex AI uses short-lived OAuth tokens fetched dynamically from `gcloud auth application-default print-access-token` (or `GOOGLE_OAUTH_ACCESS_TOKEN`).
- **Independent Project**: Kite is an independent open-source macOS project built on public Google Gemini APIs. It is not affiliated with, endorsed by, or sponsored by Google LLC.

---

## License

MIT — see [LICENSE](LICENSE).
