import AppKit
import QuickLookUI

/// Native macOS Quick Look preview panel controller for files parked on the Kite Notch Shelf.
@MainActor
public final class QuickLookPreviewController: NSObject {
    public static let shared = QuickLookPreviewController()

    private var previewURLs: [URL] = []

    public func preview(url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        previewURLs = [url]
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        NSApp.activate(ignoringOtherApps: true)
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }
}

extension QuickLookPreviewController: @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURLs.count
    }

    public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURLs[index] as NSURL
    }
}
