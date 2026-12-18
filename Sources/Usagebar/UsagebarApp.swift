import AppKit
import SwiftUI
import UsagebarCore

@main
struct UsagebarApp: App {
    /// `--preview`: fake data, no refresher/keychain/logs, popover content also shown in a normal window.
    static let isPreview = CommandLine.arguments.contains("--preview") || startsOnStats
    /// `--preview-stats`: like `--preview`, but the preview window opens on the statistics view.
    static let startsOnStats = CommandLine.arguments.contains("--preview-stats")

    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel

    init() {
        let model = Self.isPreview ? PreviewData.model() : AppModel()
        _model = State(initialValue: model)
        AppDelegate.previewModel = Self.isPreview ? model : nil
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(model: model)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "circle")
                Text(Formatting.money(model.totals.today.usd))
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            Text("Einstellungen folgen.")
                .padding(40)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var previewModel: AppModel?
    private var previewWindow: NSWindow?

    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        guard let model = Self.previewModel else { return }
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Usagebar Preview"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentView = NSHostingView(rootView: PopoverView(model: model, showingStats: UsagebarApp.startsOnStats)
            .padding(.horizontal, 24).padding(.top, 40).padding(.bottom, 24)
            .background(PreviewData.backdrop))
        window.setContentSize(window.contentView!.fittingSize)
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        previewWindow = window
    }
}
