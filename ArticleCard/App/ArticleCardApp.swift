import SwiftUI
import ArticleCardCore

@main
struct ArticleCardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @StateObject private var updates = UpdateController()

    var body: some Scene {
        Window("Article Card", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 600)
                .onAppear { delegate.model = model }
        }
        .defaultSize(width: 1240, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.checkForUpdates() }
                    .disabled(!updates.canCheckForUpdates)
            }
            CommandGroup(replacing: .undoRedo) {
                Button(model.undoTitle) { model.undo() }
                    .keyboardShortcut("z")
                    .disabled(!model.canUndo)
                Button(model.redoTitle) { model.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!model.canRedo)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Card") { model.cancel() }
                    .keyboardShortcut("n")
                Button("Paste Link") { model.pasteLink() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                Button("Type Fields by Hand") { model.startManual() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Logo and Fonts to Library") { model.saveToLibrary() }
                    .keyboardShortcut("s")
                    .disabled(!model.canSaveToLibrary)
                Divider()
                Button("Export PNG…") { model.exportPNG() }
                    .keyboardShortcut("e")
                    .disabled(!model.canExport)
                Button("Export as PSD…") { model.exportPSD() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!model.canExport)
                Divider()
                Button("Import Library…") { model.importLibrary() }
                Button("Export Library…") { model.exportLibrary() }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(updates)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private var monitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // Command-V pastes a link wherever the focus is, except inside a text field,
        // where it keeps its usual meaning.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let typing = NSApp.keyWindow?.firstResponder is NSText
            // Arrow keys move the part selected in the preview: one pixel, or ten with Shift.
            let arrows: [UInt16: (Double, Double)] = [123: (-1, 0), 124: (1, 0), 125: (0, 1), 126: (0, -1)]
            if let (dx, dy) = arrows[event.keyCode], flags.subtracting(.shift).isEmpty, !typing,
               NSApp.keyWindow?.attachedSheet == nil, let model = self?.model {
                let step: Double = flags.contains(.shift) ? 10 : 1
                let moved = MainActor.assumeIsolated { model.nudgeSelected(dx: dx * step, dy: dy * step) }
                if moved { return nil }
            }
            guard flags == .command, event.charactersIgnoringModifiers?.lowercased() == "v",
                  !typing, NSApp.keyWindow?.attachedSheet == nil,
                  let model = self?.model else { return event }
            Task { @MainActor in model.pasteLink() }
            return nil
        }
    }

    #if DEBUG
    /// Debug builds only: ARTICLECARD_UI_SNAPSHOT=<file.png> [ARTICLECARD_UI_LINK=<url>] loads the link,
    /// saves a picture of the window, and quits. Used to check the interface without a person.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard let path = ProcessInfo.processInfo.environment["ARTICLECARD_UI_SNAPSHOT"], !snapshotStarted else { return }
        snapshotStarted = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let link = ProcessInfo.processInfo.environment["ARTICLECARD_UI_LINK"] {
                if link == "manual" { model?.startManual() } else { model?.start(with: link) }
                for _ in 0..<120 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    if model?.preview != nil && model?.isLoading == false { break }
                    if !(model?.linkMessage.isEmpty ?? true) { break }
                }
                if ProcessInfo.processInfo.environment["ARTICLECARD_UI_IMAGE"] != nil { model?.showImage.wrappedValue = true }
                if ProcessInfo.processInfo.environment["ARTICLECARD_UI_DARK"] != nil { model?.theme.wrappedValue = .dark }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            if let view = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil })?.contentView?.superview,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            let size = model?.preview?.representations.first.map { "\($0.pixelsWide)x\($0.pixelsHigh)" } ?? "none"
            print("UI_RESULT preview=\(size) headline=\(model?.card?.article.headline ?? "") message=\(model?.linkMessage ?? "") publications=\(model?.publications.count ?? 0) library=\(model?.library.root.path ?? "")")
            NSApp.terminate(nil)
        }
    }
    private var snapshotStarted = false
    #endif

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
