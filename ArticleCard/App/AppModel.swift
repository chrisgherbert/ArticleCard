import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ArticleCardCore

/// The app's state. Views read it and call its methods; it calls Services and holds Models.
/// Nothing here fetches or parses by itself.
@MainActor
final class AppModel: ObservableObject {
    // The card being made
    @Published var link = ""
    @Published private(set) var card: PreparedCard?
    @Published private(set) var options = CardOptions()
    @Published private(set) var isManual = false

    // Preview
    @Published private(set) var preview: NSImage?
    /// Where each element sits in the preview and how big its text is, from the last render.
    @Published private(set) var elementRects: [CardElement: CGRect] = [:]
    @Published private(set) var cardRect = CGRect.zero
    @Published private(set) var elementSizes: [CardElement: Double] = [:]
    @Published private(set) var canvasSize = CGSize(width: 1600, height: 900)
    @Published private(set) var previewFile: URL?
    @Published private(set) var isLoading = false
    @Published private(set) var isExporting = false
    @Published private(set) var status = ""

    // Inline messages, shown next to the field with the problem
    @Published private(set) var linkMessage = ""
    @Published private(set) var offerManual = false
    @Published private(set) var logoMessages: [String] = []
    @Published private(set) var headlineMessage = ""
    @Published private(set) var subheadMessage = ""
    @Published private(set) var libraryMessage = ""

    // Library
    @Published private(set) var publications: [Publication] = []
    @Published var selection: String?
    @Published var removalCandidate: Publication?
    @Published var showingAddPublication = false

    let pipeline = CardPipeline()
    /// The app's own undo history. The window's would lose Command-Z to whichever text field
    /// has the keyboard, so Undo and Redo in the Edit menu always come here instead.
    let undoManager: UndoManager? = UndoManager()

    var undoTitle: String { undoManager?.undoMenuItemTitle ?? "Undo" }
    var redoTitle: String { undoManager?.redoMenuItemTitle ?? "Redo" }
    var canUndo: Bool { undoManager?.canUndo ?? false }
    var canRedo: Bool { undoManager?.canRedo ?? false }

    func undo() {
        NSApp.keyWindow?.makeFirstResponder(nil)        // finish any typing first
        lastEdit = nil
        undoManager?.undo()
        objectWillChange.send()
    }

    func redo() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        lastEdit = nil
        undoManager?.redo()
        objectWillChange.send()
    }
    private var renderTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var lastEdit: (field: String, at: Date)?
    private var ignoreNextLinkChange = false

    var library: LogoLibrary { pipeline.library }
    var hasCard: Bool { card != nil }
    var canExport: Bool { card != nil && !(card?.article.headline.isEmpty ?? true) && !isLoading && !isExporting }
    var canSaveToLibrary: Bool { (card?.hasUnsavedLibraryData ?? false) && Domain.isValid(card?.article.domain ?? "") }

    init() {
        publications = library.publications
    }

    // MARK: - Starting a card

    /// Called when the link field changes. A whole link arriving at once is a paste: load it.
    func linkEdited(from old: String, to new: String) {
        if ignoreNextLinkChange { ignoreNextLinkChange = false; return }
        linkMessage = ""
        offerManual = false
        let grewAtOnce = abs(new.count - old.count) > 8
        if grewAtOnce, CardPipeline.parseLink(new) != nil { load() }
    }

    func pasteLink() {
        guard let text = NSPasteboard.general.string(forType: .string) ?? NSPasteboard.general.string(forType: .URL) else { return }
        start(with: text)
    }

    func start(with text: String) {
        ignoreNextLinkChange = true
        link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        load()
    }

    func load() {
        guard let url = CardPipeline.parseLink(link) else {
            linkMessage = link.isEmpty ? "Paste an article link." : "That is not a link the app accepts. Only public http and https links work."
            offerManual = false
            return
        }
        loadTask?.cancel()
        linkMessage = ""
        offerManual = false
        isLoading = true
        status = "Loading the page…"
        pipeline.aiFallback = AppSettings.neverUseAI ? nil : .standard()
        loadTask = Task {
            defer { isLoading = false }
            do {
                let prepared = try await pipeline.prepare(url)
                guard !Task.isCancelled else { return }
                adopt(prepared, manual: false)
                status = prepared.aiProvider.map { "Some fields were filled by the \($0). Check them before exporting." } ?? ""
                if let pub = prepared.publication { selection = pub.domain }
            } catch is CancellationError {
            } catch let error as FetchError {
                guard !Task.isCancelled else { return }
                status = ""
                linkMessage = error.localizedDescription
                offerManual = error.suggestsManual
            } catch {
                guard !Task.isCancelled else { return }
                status = ""
                linkMessage = error.localizedDescription
                offerManual = true
            }
        }
    }

    /// Manual mode: skip fetching and type the fields in. A saved logo and fonts still apply.
    func startManual(domain: String? = nil) {
        loadTask?.cancel()
        isLoading = true
        Task {
            let prepared = await pipeline.prepareManual(link: CardPipeline.parseLink(link), domain: domain)
            adopt(prepared, manual: true)
            isLoading = false
            linkMessage = ""
            offerManual = false
            status = "Type the fields in on the right."
        }
    }

    private func adopt(_ prepared: PreparedCard, manual: Bool) {
        card = prepared
        isManual = manual
        var fresh = CardOptions()
        fresh.theme = options.theme
        fresh.cardShape = options.cardShape          // format choices carry over to the next article
        fresh.photoShape = options.photoShape
        fresh.alignments = options.alignments
        selectedElement = nil
        fresh.showSubhead = true
        fresh.showImage = false
        fresh.showCredit = true
        options = fresh
        undoManager?.removeAllActions()
        scheduleRender(immediately: true)
    }

    /// Cancel: stop loading, or clear the card.
    func cancel() {
        if isLoading {
            loadTask?.cancel()
            isLoading = false
            status = ""
            return
        }
        card = nil
        preview = nil
        previewFile = nil
        link = ""
        status = ""
        linkMessage = ""
        offerManual = false
        logoMessages = []
        headlineMessage = ""
        subheadMessage = ""
        undoManager?.removeAllActions()
    }

    // MARK: - Editing (every change redraws the preview and can be undone)

    func field(_ name: String) -> Binding<String> {
        Binding(get: { [weak self] in self?.value(name) ?? "" },
                set: { [weak self] in self?.setField(name, to: $0) })
    }

    private func value(_ name: String) -> String {
        guard let card else { return "" }
        switch name {
        case "credit": return card.article.credit
        case "publication": return card.article.publicationName
        default: return card.article.value(of: name)
        }
    }

    private func setField(_ name: String, to value: String) {
        guard var next = card, self.value(name) != value else { return }
        switch name {
        case "credit": next.article.credit = value
        case "publication": next.article.publicationName = value
        default: next.article.set(name, to: value)
        }
        next.article.aiFilled.remove(name)              // edited by hand: no longer an AI answer
        // Typing in one field is one undo step, not one per letter.
        let continuing = lastEdit.map { $0.field == name && Date().timeIntervalSince($0.at) < 2 } ?? false
        apply(next, options, undoName: "Edit \(name.capitalized)", registerUndo: !continuing)
        lastEdit = (name, Date())
    }

    func isAIFilled(_ name: String) -> Bool { card?.article.aiFilled.contains(name) ?? false }

    var theme: Binding<CardTheme> { option(\.theme, "Change Theme") }
    var showSubhead: Binding<Bool> { option(\.showSubhead, "Change Subhead") }
    var showImage: Binding<Bool> { option(\.showImage, "Change Article Image") }
    var showCredit: Binding<Bool> { option(\.showCredit, "Change Photo Credit") }
    func alignment(_ element: CardElement) -> Binding<CardAlignment> {
        Binding(get: { [weak self] in (self?.options ?? CardOptions()).alignment(of: element) },
                set: { [weak self] new in
                    guard let self, self.options.alignment(of: element) != new else { return }
                    var next = self.options
                    next.alignments[element] = new
                    self.apply(self.card, next, undoName: "Align \(element.label)")
                })
    }
    var cardShape: Binding<CardShape> { option(\.cardShape, "Change Card Shape") }
    var photoShape: Binding<PhotoShape> { option(\.photoShape, "Change Photo Shape") }

    // MARK: Fonts and sizes, one per text element

    /// Font families installed on this Mac, for the font menus.
    static let fontFamilies: [String] = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") && CardRenderer.cssName($0) == $0 }
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

    /// The font picked for an element; "" means the publication's own font.
    func font(_ element: CardElement) -> Binding<String> {
        Binding(get: { [weak self] in self?.options.fonts[element] ?? "" },
                set: { [weak self] new in
                    guard let self, (self.options.fonts[element] ?? "") != new else { return }
                    var next = self.options
                    next.fonts[element] = new.isEmpty ? nil : new
                    self.apply(self.card, next, undoName: "Change \(element.label) Font")
                })
    }

    /// The font an element uses when none is picked.
    func automaticFont(_ element: CardElement) -> String {
        (element == .headline ? card?.headlineFont.family : card?.bodyFont.family) ?? ""
    }

    /// The size an element is drawn at: the one picked, else the one the card chose.
    func size(_ element: CardElement) -> Binding<Double> {
        Binding(get: { [weak self] in
                    let range = element.sizeRange
                    let value = self?.options.sizes[element] ?? self?.elementSizes[element] ?? range.lowerBound
                    return min(max(value, range.lowerBound), range.upperBound)
                },
                set: { [weak self] new in
                    guard let self else { return }
                    let rounded = new.rounded()
                    guard self.options.sizes[element] != rounded else { return }
                    var next = self.options
                    next.sizes[element] = rounded
                    // Sliding is one undo step, not one per pixel.
                    let key = "size-\(element.rawValue)"
                    let continuing = self.lastEdit.map { $0.field == key && Date().timeIntervalSince($0.at) < 2 } ?? false
                    self.apply(self.card, next, undoName: "Change \(element.label) Size", registerUndo: !continuing)
                    self.lastEdit = (key, Date())
                })
    }

    func hasPickedSize(_ element: CardElement) -> Bool { options.sizes[element] != nil }

    func useAutomaticSize(_ element: CardElement) {
        guard options.sizes[element] != nil else { return }
        var next = options
        next.sizes[element] = nil
        lastEdit = nil
        apply(card, next, undoName: "Reset \(element.label) Size")
    }

    // MARK: Moving elements by dragging in the preview

    private var moveStart: (options: CardOptions, offset: CardOffset)?

    /// Called as an element is dragged: `by` is the whole drag so far, in template pixels.
    func move(_ element: CardElement, by delta: CGSize) {
        if moveStart == nil { moveStart = (options, options.offsets[element] ?? CardOffset()) }
        guard let start = moveStart else { return }
        let limit = Double(max(canvasSize.width, canvasSize.height))
        let x = min(max(start.offset.x + delta.width, -limit), limit)
        let y = min(max(start.offset.y + delta.height, -limit), limit)
        options.offsets[element] = CardOffset(x: x.rounded(), y: y.rounded())
        renderLive()
    }

    /// The drag ended: the whole move becomes one undo step.
    func finishMove(_ element: CardElement) {
        guard let start = moveStart else { return }
        moveStart = nil
        let moved = options
        guard moved != start.options else { return }
        options = start.options
        lastEdit = nil
        apply(card, moved, undoName: "Move \(element.label)")
    }

    /// The part picked by clicking it in the preview. Arrow keys move it.
    @Published private(set) var selectedElement: CardElement?

    func select(_ element: CardElement?) {
        selectedElement = element
        // Take the keyboard away from any text field, so the arrow keys reach the card.
        if element != nil { NSApp.keyWindow?.makeFirstResponder(nil) }
    }

    /// Moves the selected part by a step, in template pixels. Returns false when nothing is selected.
    @discardableResult
    func nudgeSelected(dx: Double, dy: Double) -> Bool {
        guard let element = selectedElement, card != nil, elementRects[element] != nil else { return false }
        var next = options
        let old = next.offsets[element] ?? CardOffset()
        next.offsets[element] = CardOffset(x: old.x + dx, y: old.y + dy)
        // A run of key presses is one undo step.
        let key = "nudge-\(element.rawValue)"
        let continuing = lastEdit.map { $0.field == key && Date().timeIntervalSince($0.at) < 2 } ?? false
        apply(card, next, undoName: "Move \(element.label)", registerUndo: !continuing)
        lastEdit = (key, Date())
        return true
    }

    var hasMovedElements: Bool { options.offsets.values.contains { !$0.isZero } }

    func resetPositions() {
        guard hasMovedElements else { return }
        var next = options
        next.offsets = [:]
        apply(card, next, undoName: "Reset Positions")
    }

    private func option<T: Equatable>(_ path: WritableKeyPath<CardOptions, T>, _ name: String) -> Binding<T> {
        Binding(get: { [weak self] in self?.options[keyPath: path] ?? CardOptions()[keyPath: path] },
                set: { [weak self] new in
                    guard let self, self.options[keyPath: path] != new else { return }
                    var next = self.options
                    next[keyPath: path] = new
                    self.apply(self.card, next, undoName: name)
                })
    }

    private func apply(_ newCard: PreparedCard?, _ newOptions: CardOptions, undoName: String, registerUndo: Bool = true) {
        let oldCard = card, oldOptions = options
        if registerUndo, let undoManager {
            undoManager.registerUndo(withTarget: self) { model in
                model.lastEdit = nil
                model.apply(oldCard, oldOptions, undoName: undoName)
            }
            undoManager.setActionName(undoName)
        }
        card = newCard
        options = newOptions
        scheduleRender()
    }

    // MARK: - Preview

    private func scheduleRender(immediately: Bool = false) {
        renderTask?.cancel()
        renderTask = Task {
            if !immediately { try? await Task.sleep(nanoseconds: 120_000_000) }
            guard !Task.isCancelled else { return }
            await renderOnce(writeFile: true)
        }
    }

    private var liveRendering = false
    private var livePending = false

    /// For dragging: redraws straight away, and again as soon as that finishes if more
    /// changes arrived meanwhile, so the preview follows the pointer without a queue building up.
    private func renderLive() {
        if liveRendering { livePending = true; return }
        liveRendering = true
        renderTask?.cancel()
        Task {
            await renderOnce(writeFile: false)
            liveRendering = false
            if livePending { livePending = false; renderLive() }
        }
    }

    private func renderOnce(writeFile: Bool) async {
        guard let card else { return }
        let options = self.options
        guard let (output, warnings) = try? await pipeline.render(card, options: options), !Task.isCancelled else { return }
        preview = NSImage(cgImage: output.image, size: output.canvas)
        elementRects = output.rects
        cardRect = output.cardRect
        elementSizes = output.sizes
        canvasSize = output.canvas
        logoMessages = warnings
        headlineMessage = output.headlineTruncated ? "Too long to fit, so it has been cut short." : ""
        subheadMessage = output.droppedSubhead ? "Left out: there was not enough room on the card." : ""
        guard writeFile else { return }
        // A real file behind the preview, so it can be dragged straight into a video editor.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ArticleCard Drag", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(CardPipeline.fileName(for: card.article, options: options) + ".png")
        if (try? output.png.write(to: file, options: .atomic)) != nil { previewFile = file }
    }

    // MARK: - Export

    func exportPNG() { export(psd: AppSettings.exportBoth, png: true) }
    func exportPSD() { export(psd: true, png: AppSettings.exportBoth) }

    private func export(psd: Bool, png: Bool) {
        guard canExport, let card else { return }
        let options = self.options
        let base = CardPipeline.fileName(for: card.article, options: options)

        // The sandbox only lets the app write where the person points, so ask each time.
        var pngURL: URL?, psdURL: URL?
        if psd && png {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "Export"
            panel.message = "Choose a folder for \(base).png and \(base).psd"
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            pngURL = folder.appendingPathComponent(base + ".png")
            psdURL = folder.appendingPathComponent(base + ".psd")
        } else {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = base + (psd ? ".psd" : ".png")
            panel.allowedContentTypes = [psd ? (UTType(filenameExtension: "psd") ?? .data) : .png]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            if psd { psdURL = url } else { pngURL = url }
        }

        isExporting = true
        status = "Exporting…"
        Task {
            defer { isExporting = false }
            do {
                if let pngURL {
                    let (output, _) = try await pipeline.render(card, options: options)
                    try PNGExporter.write(output, to: pngURL)
                }
                if let psdURL {
                    try await pipeline.psd(card, options: options).write(to: psdURL, options: .atomic)
                }
                status = "Exported " + [pngURL, psdURL].compactMap { $0?.lastPathComponent }.joined(separator: " and ")
            } catch {
                status = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Library

    func refreshLibrary() { publications = library.publications }

    /// Command-S: save the freshly pulled logo and matched fonts for this publication.
    func saveToLibrary() {
        guard var next = card, canSaveToLibrary else { return }
        let before = card
        let previous = snapshot(of: next.article.domain)
        do {
            let entry = try pipeline.saveToLibrary(&next)
            card = next
            refreshLibrary()
            selection = entry.domain
            libraryMessage = ""
            status = "Saved \(entry.name) to the library."
            undoManager?.registerUndo(withTarget: self) { model in
                model.restore(previous, domain: entry.domain)
                if model.card?.article.domain == entry.domain { model.card = before }
                model.status = ""
            }
            undoManager?.setActionName("Save to Library")
        } catch {
            libraryMessage = error.localizedDescription
        }
    }

    func rename(_ publication: Publication, to name: String) {
        let old = publication.name
        guard (try? library.rename(domain: publication.domain, to: name)) != nil else { return }
        refreshLibrary()
        undoManager?.registerUndo(withTarget: self) { model in
            if let current = model.library.publication(for: publication.domain) { model.rename(current, to: old) }
        }
        undoManager?.setActionName("Rename Publication")
    }

    func confirmRemoval() {
        guard let publication = removalCandidate else { return }
        removalCandidate = nil
        let previous = snapshot(of: publication.domain)
        guard (try? library.remove(domain: publication.domain)) != nil else { return }
        if selection == publication.domain { selection = nil }
        refreshLibrary()
        undoManager?.registerUndo(withTarget: self) { model in model.restore(previous, domain: publication.domain) }
        undoManager?.setActionName("Remove Publication")
    }

    /// Replaces a publication's logo with an image file (dropped on its row, or chosen).
    func replaceLogo(domain: String, name: String = "", with data: Data) {
        let previous = snapshot(of: domain)
        Task {
            do {
                let entry = try await library.saveLogo(domain: domain, name: name, imageData: data)
                refreshLibrary()
                selection = entry.domain
                libraryMessage = ""
                reloadSavedLogo(for: entry.domain)
                undoManager?.registerUndo(withTarget: self) { model in
                    model.restore(previous, domain: entry.domain)
                    model.reloadSavedLogo(for: entry.domain)
                }
                undoManager?.setActionName("Replace Logo")
            } catch {
                libraryMessage = error.localizedDescription
            }
        }
    }

    func addPublication(domain: String, name: String, logo: Data) {
        replaceLogo(domain: domain, name: name, with: logo)
    }

    /// Pull fresh logo candidates from the page, ignoring the saved one.
    func repullLogo() {
        guard let card, card.article.url != nil else { return }
        Task {
            if let logo = await LogoResolver.resolve(card.article.logoCandidates, referer: card.article.url) {
                guard var next = self.card else { return }
                next.apply(logo)
                apply(next, options, undoName: "Pull Logo Again")
            } else {
                libraryMessage = "No logo could be pulled from the page."
            }
        }
    }

    func exportLibrary() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Article Card Library.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try library.exportData().write(to: url, options: .atomic); status = "Library exported." }
        catch { status = "Export failed: \(error.localizedDescription)" }
    }

    func importLibrary() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try library.importData(Data(contentsOf: url))
            refreshLibrary()
            status = "Imported \(count) publication\(count == 1 ? "" : "s")."
        } catch {
            status = error.localizedDescription
        }
    }

    private typealias Saved = (entry: Publication, logo: Data?, logoDark: Data?)

    private func snapshot(of domain: String) -> Saved? {
        guard let entry = library.publication(for: domain) else { return nil }
        return (entry, library.logoData(entry, dark: false), library.logoData(entry, dark: true))
    }

    private func restore(_ saved: Saved?, domain: String) {
        try? library.remove(domain: domain)
        if let saved { try? library.restore(saved.entry, logo: saved.logo, logoDark: saved.logoDark) }
        refreshLibrary()
    }

    /// After the library changes, show the saved logo on the open card for that publication.
    private func reloadSavedLogo(for domain: String) {
        guard var next = card, next.article.domain == domain else { return }
        pipeline.useSavedLogo(&next)
        card = next
        scheduleRender()
    }
}

/// User settings. The API key is not here: it lives in the Keychain.
enum AppSettings {
    static let neverUseAIKey = "neverUseAI"
    static let exportBothKey = "exportBoth"

    static var neverUseAI: Bool {
        UserDefaults.standard.object(forKey: neverUseAIKey) as? Bool ?? true        // AI is off unless switched on
    }
    static var exportBoth: Bool { UserDefaults.standard.bool(forKey: exportBothKey) }
}
