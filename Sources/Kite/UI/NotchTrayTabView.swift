import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum TraySection: String, CaseIterable, Identifiable {
    case files = "Files"
    case clipboard = "Clipboard"

    var id: String { rawValue }
}

/// Native macOS Notch Tray holding two zero-clutter workspaces:
/// 1) File Shelf: drop files/screenshots to carry across Spaces and drag back out into Mail, Slack, or Finder.
/// 2) Private Clipboard: last ~20 in-memory text/image clips with 1-click paste or instant Gemini quick actions.
public struct NotchTrayTabView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    @ObservedObject public var shelfStore: NotchShelfStore
    @ObservedObject public var clipboardService: ClipboardHistoryService
    public let accentColor: Color

    @State private var section: TraySection = .files
    @State private var clipboardSearchQuery: String = ""

    public init(
        coordinator: KiteCoordinator,
        shelfStore: NotchShelfStore,
        clipboardService: ClipboardHistoryService,
        accentColor: Color
    ) {
        self.coordinator = coordinator
        self.shelfStore = shelfStore
        self.clipboardService = clipboardService
        self.accentColor = accentColor
    }

    public var body: some View {
        VStack(spacing: 8) {
            topHeaderBar
                .padding(.horizontal, 14)
                .padding(.top, 5)

            Group {
                switch section {
                case .files:
                    filesSection
                case .clipboard:
                    clipboardSection
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
        }
        .onAppear {
            shelfStore.pruneMissingFiles()
        }
    }

    // MARK: - Segmented Section Bar

    private var topHeaderBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(TraySection.allCases) { item in
                    let isSelected = section == item
                    let count = item == .files ? shelfStore.items.count : clipboardService.entries.count
                    Button {
                        coordinator.performNotchHaptic(.alignment)
                        withAnimation(.easeOut(duration: 0.16)) {
                            section = item
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(item.rawValue)
                                .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(isSelected ? .white.opacity(0.75) : .white.opacity(0.42))
                            }
                        }
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.60))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? Color.white.opacity(0.16) : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(0.22))
            )

            Spacer(minLength: 8)

            if section == .files {
                Button {
                    coordinator.performNotchHaptic(.alignment)
                    pickFilesToPark()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Add Files to Shelf")

                if !shelfStore.items.isEmpty {
                    Button("Clear") {
                        coordinator.performNotchHaptic(.alignment)
                        shelfStore.clearAll()
                    }
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.white.opacity(0.56))
                    .buttonStyle(.plain)
                }
            } else if !clipboardService.entries.isEmpty {
                let hasUnpinned = clipboardService.entries.contains { !$0.isPinned }
                Button(hasUnpinned ? "Clear" : "Clear All") {
                    coordinator.performNotchHaptic(.alignment)
                    if hasUnpinned {
                        clipboardService.clearUnpinned()
                    } else {
                        clipboardService.clearAll()
                    }
                }
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.white.opacity(0.56))
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Files Shelf Section

    @ViewBuilder
    private var filesSection: some View {
        if shelfStore.items.isEmpty {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            VStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(.white.opacity(0.62))
                Text("Drop files or screenshots here")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.90))
                Text("Drag them back out into Mail, Slack, or Finder")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.white.opacity(0.48))
                Button("Choose Files…") {
                    coordinator.performNotchHaptic(.alignment)
                    pickFilesToPark()
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(accentColor)
                .padding(.top, 2)
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                shape.fill(Color.white.opacity(0.045))
                    .overlay(
                        shape.strokeBorder(
                            Color.white.opacity(0.14),
                            style: StrokeStyle(lineWidth: 0.75, dash: [5, 4])
                        )
                    )
            )
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(shelfStore.items.enumerated()), id: \.element.id) { idx, item in
                        ShelfItemRow(
                            item: item,
                            accentColor: accentColor,
                            onPreview: {
                                coordinator.previewShelfItem(item)
                            },
                            onExtractText: {
                                coordinator.extractTextFromShelfItem(item)
                            },
                            onAskKite: {
                                coordinator.askKiteAboutShelfItem(item)
                            },
                            onReveal: {
                                coordinator.performNotchHaptic(.alignment)
                                NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
                            },
                            onRemove: {
                                coordinator.performNotchHaptic(.alignment)
                                shelfStore.remove(id: item.id)
                            }
                        )
                        if idx < shelfStore.items.count - 1 {
                            Rectangle()
                                .fill(Color.white.opacity(0.075))
                                .frame(height: 0.5)
                                .padding(.leading, 50)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                        )
                )
            }
        }
    }

    // MARK: - Private Clipboard Section

    @ViewBuilder
    private var clipboardSection: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if !coordinator.settings.enableClipboardHistory {
            VStack(spacing: 8) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(.white.opacity(0.60))
                Text("Clipboard history is paused")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Stays strictly in memory and skips password managers")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.white.opacity(0.46))
                Button("Enable") {
                    coordinator.performNotchHaptic(.alignment)
                    coordinator.settings.enableClipboardHistory = true
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(accentColor)
                .padding(.top, 2)
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                shape.fill(Color.white.opacity(0.045))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
            )
        } else if clipboardService.entries.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(.white.opacity(0.58))
                Text("Copied text & images appear here")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Password managers and concealed clips are automatically skipped")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.white.opacity(0.46))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                shape.fill(Color.white.opacity(0.045))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
            )
        } else {
            let filtered = clipboardService.filteredEntries(query: clipboardSearchQuery)
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.44))
                    TextField("Search clipboard…", text: $clipboardSearchQuery)
                        .textFieldStyle(.plain)
                        .focusEffectDisabled()
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white)
                    if !clipboardSearchQuery.isEmpty {
                        Button {
                            clipboardSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                        )
                )

                if filtered.isEmpty {
                    VStack(spacing: 4) {
                        Spacer(minLength: 8)
                        Text("No matching clips")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.68))
                        Spacer(minLength: 8)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, entry in
                                ClipboardEntryRow(
                                    entry: entry,
                                    accentColor: accentColor,
                                    onPaste: {
                                        coordinator.pasteClipboardEntry(entry)
                                    },
                                    onCopy: {
                                        coordinator.copyClipboardEntry(entry)
                                    },
                                    onTogglePin: {
                                        coordinator.performNotchHaptic(.alignment)
                                        clipboardService.togglePin(id: entry.id)
                                    },
                                    onExtractText: {
                                        coordinator.extractTextFromClipboardEntry(entry)
                                    },
                                    onAIAction: { action in
                                        coordinator.runClipboardAIAction(action, on: entry)
                                    },
                                    onRemove: {
                                        coordinator.performNotchHaptic(.alignment)
                                        clipboardService.remove(id: entry.id)
                                    }
                                )
                                if idx < filtered.count - 1 {
                                    Rectangle()
                                        .fill(Color.white.opacity(0.075))
                                        .frame(height: 0.5)
                                        .padding(.leading, 46)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                                )
                        )
                    }
                }
            }
        }
    }

    private func pickFilesToPark() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Shelf"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            coordinator.parkDroppedURLs(panel.urls)
        }
    }
}

// MARK: - Shelf Item Row (Drag Out Anywhere)

private struct ShelfItemRow: View {
    let item: ShelfItem
    let accentColor: Color
    let onPreview: () -> Void
    let onExtractText: () -> Void
    let onAskKite: () -> Void
    let onReveal: () -> Void
    let onRemove: () -> Void

    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            thumbnail
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)
                Text(metadataLine)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(.white.opacity(0.48))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            HStack(spacing: 3) {
                rowIconButton(systemImage: "eye", help: "Quick Look Preview", tint: .white.opacity(0.76), action: onPreview)
                if item.isImage {
                    rowIconButton(systemImage: "text.viewfinder", help: "Extract Text (OCR)", tint: .white.opacity(0.76), action: onExtractText)
                }
                rowIconButton(systemImage: "sparkles", help: "Ask Kite", tint: accentColor, action: onAskKite)
                rowIconButton(systemImage: "folder", help: "Reveal in Finder", tint: .white.opacity(0.76), action: onReveal)
                rowIconButton(systemImage: "xmark", help: "Remove from Shelf", tint: .white.opacity(0.55), action: onRemove)
            }
            .opacity(hovered ? 1.0 : 0.62)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(hovered ? Color.white.opacity(0.07) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onDrag {
            NSItemProvider(contentsOf: item.fileURL) ?? NSItemProvider()
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if item.isImage, let img = NSImage(contentsOf: item.fileURL) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.fileURL.path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)
        }
    }

    private var metadataLine: String {
        if item.formattedSize.isEmpty {
            return "Drag to share"
        }
        return "\(item.formattedSize) · Drag to share"
    }

    private func rowIconButton(systemImage: String, help: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Clipboard Entry Row (1-Click Paste + AI Quick Actions)

private struct ClipboardEntryRow: View {
    let entry: ClipboardEntry
    let accentColor: Color
    let onPaste: () -> Void
    let onCopy: () -> Void
    let onTogglePin: () -> Void
    let onExtractText: () -> Void
    let onAIAction: (ClipboardAIAction) -> Void
    let onRemove: () -> Void

    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onPaste) {
                HStack(spacing: 10) {
                    leadingPreview
                        .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 4) {
                            if entry.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(accentColor)
                            }
                            Text(entry.previewText)
                                .font(.system(size: 12, weight: entry.isPinned ? .medium : .regular))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                        }
                        Text(subtitleText)
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to paste")

            HStack(spacing: 2) {
                Button(action: onTogglePin) {
                    Image(systemName: entry.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(entry.isPinned ? accentColor : .white.opacity(0.58))
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(entry.isPinned ? "Unpin clip" : "Pin clip")

                if entry.kind == .image {
                    Button(action: onExtractText) {
                        Image(systemName: "text.viewfinder")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Extract Text (OCR)")
                }

                Menu {
                    ForEach(ClipboardAIAction.allCases) { action in
                        Button {
                            onAIAction(action)
                        } label: {
                            Label(action.rawValue, systemImage: action.systemImage)
                        }
                    }
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("AI Quick Actions")

                Button(action: onCopy) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.70))
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Copy")

                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.50))
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Remove")
            }
            .opacity(hovered ? 1.0 : 0.65)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(hovered ? Color.white.opacity(0.07) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }

    @ViewBuilder
    private var leadingPreview: some View {
        if entry.kind == .image, let data = entry.imageJPEGData, let img = NSImage(data: data) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: 28, height: 28)
                .overlay(
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.68))
                )
        }
    }

    private var subtitleText: String {
        let rel = Self.relativeTimeString(from: entry.copiedAt)
        if let app = entry.sourceAppName, !app.isEmpty {
            return "\(app) · \(rel)"
        }
        return rel
    }

    private static func relativeTimeString(from date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 45 { return "Just now" }
        if seconds < 3600 { return "\(max(1, seconds / 60))m ago" }
        if seconds < 86_400 { return "\(max(1, seconds / 3600))h ago" }
        return "\(max(1, seconds / 86_400))d ago"
    }
}
