import SwiftUI
import UniformTypeIdentifiers
import ArticleCardCore

/// The link field, the live preview, the options beside it, and the buttons at the bottom right.
struct CardEditorView: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var linkFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            linkBar
            Divider()
            HStack(spacing: 0) {
                CardPreviewView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                OptionsPanel()
                    .frame(width: 330)
            }
            Divider()
            bottomBar
        }
        .onAppear { linkFocused = true }
    }

    private var linkBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Article link", text: $model.link, prompt: Text("Paste an article link"))
                    .textFieldStyle(.roundedBorder)
                    .focused($linkFocused)
                    .onSubmit { model.load() }
                    .onChange(of: model.link) { old, new in model.linkEdited(from: old, to: new) }
                Button("Paste") { model.pasteLink() }
                    .help("Paste a link from the clipboard (Command-V)")
                Button("Load") { model.load() }
                    .disabled(model.link.isEmpty || model.isLoading)
            }
            // Problems are shown here, next to the field, rather than in an alert.
            if !model.linkMessage.isEmpty {
                HStack(spacing: 10) {
                    Label(model.linkMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                    if model.offerManual {
                        Button("Type the Fields by Hand") { model.startManual() }
                            .controlSize(.small)
                    }
                }
            }
        }
        .padding(12)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if model.isLoading || model.isExporting {
                ProgressView().controlSize(.small)
            }
            Text(model.status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button("Cancel", role: .cancel) { model.cancel() }
                .keyboardShortcut(.cancelAction)
                .disabled(!model.hasCard && !model.isLoading)
            Button("Export as PSD…") { model.exportPSD() }
                .disabled(!model.canExport)
            // The one default button: bottom right, accent colour, triggered by Return.
            Button("Export PNG") { model.exportPNG() }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canExport)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Lets each part of the card be dragged to a new place, with guides that appear when it
/// lines up with the card or with another part. Sits exactly over the preview image.
private struct ElementDragLayer: View {
    @EnvironmentObject private var model: AppModel
    @State private var hovered: CardElement?
    @State private var drag: ActiveDrag?

    /// Everything fixed at the moment a drag starts, in template pixels.
    private struct ActiveDrag {
        var element: CardElement
        var startRect: CGRect
        var xTargets: [CGFloat]
        var yTargets: [CGFloat]
        var rect: CGRect
        var xGuides: [CGFloat] = []
        var yGuides: [CGFloat] = []
    }

    /// Smaller things first, so the credit under the photo can be picked on its own.
    private static let pickOrder: [CardElement] = [.credit, .logo, .subhead, .headline, .image, .meta]
    /// How close, in screen points, an edge must come to a guide before it snaps.
    private static let snapDistance: CGFloat = 6
    private static let guideColor = Color(red: 1, green: 0.2, blue: 0.55)

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / max(model.canvasSize.width, 1)
            ZStack(alignment: .topLeading) {
                Color.clear
                if let drag {
                    guides(drag, scale: scale, size: geo.size)
                    outline(drag.rect, scale: scale, dashed: false)
                } else {
                    if let selected = model.selectedElement, let rect = model.elementRects[selected] {
                        outline(rect, scale: scale, dashed: false)
                    }
                    if let hovered, hovered != model.selectedElement, let rect = model.elementRects[hovered] {
                        outline(rect, scale: scale, dashed: true)
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard drag == nil else { return }
                if case .active(let point) = phase { hovered = element(at: point, scale: scale) } else { hovered = nil }
            }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { gesture in
                        if drag == nil {
                            drag = begin(at: gesture.startLocation, scale: scale)
                            model.select(drag?.element)
                        }
                        guard var active = drag else { return }
                        var delta = CGSize(width: gesture.translation.width / scale, height: gesture.translation.height / scale)
                        active.xGuides = []
                        active.yGuides = []
                        // Holding Command moves freely, without snapping.
                        if !NSEvent.modifierFlags.contains(.command) {
                            let reach = Self.snapDistance / scale
                            let moved = active.startRect.offsetBy(dx: delta.width, dy: delta.height)
                            if let snap = Self.snap([moved.minX, moved.midX, moved.maxX], to: active.xTargets, within: reach) {
                                delta.width += snap.shift
                                active.xGuides = snap.lines
                            }
                            if let snap = Self.snap([moved.minY, moved.midY, moved.maxY], to: active.yTargets, within: reach) {
                                delta.height += snap.shift
                                active.yGuides = snap.lines
                            }
                        }
                        active.rect = active.startRect.offsetBy(dx: delta.width, dy: delta.height)
                        drag = active
                        model.move(active.element, by: delta)
                    }
                    .onEnded { _ in
                        if let drag { model.finishMove(drag.element) }
                        drag = nil
                    }
            )
            // A click picks a part (or, on empty space, nothing) for the arrow keys.
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                model.select(element(at: tap.location, scale: scale))
            })
            .help("Drag the logo, headline, subhead, photo, credit or byline to move it. Guides show when it lines up; hold Command to move freely. Click a part, then use the arrow keys to nudge it (Shift for bigger steps).")
        }
    }

    private func outline(_ rect: CGRect, scale: CGFloat, dashed: Bool) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: dashed ? [5, 4] : []))
            .frame(width: rect.width * scale + 8, height: rect.height * scale + 8)
            .offset(x: rect.minX * scale - 4, y: rect.minY * scale - 4)
            .allowsHitTesting(false)
    }

    /// Guide lines run the full height or width of the card.
    private func guides(_ drag: ActiveDrag, scale: CGFloat, size: CGSize) -> some View {
        let card = model.cardRect.isEmpty ? CGRect(origin: .zero, size: model.canvasSize) : model.cardRect
        return ZStack(alignment: .topLeading) {
            ForEach(drag.xGuides, id: \.self) { x in
                Rectangle().fill(Self.guideColor)
                    .frame(width: 1, height: card.height * scale)
                    .offset(x: x * scale - 0.5, y: card.minY * scale)
            }
            ForEach(drag.yGuides, id: \.self) { y in
                Rectangle().fill(Self.guideColor)
                    .frame(width: card.width * scale, height: 1)
                    .offset(x: card.minX * scale, y: y * scale - 0.5)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func element(at point: CGPoint, scale: CGFloat) -> CardElement? {
        let spot = CGPoint(x: point.x / scale, y: point.y / scale)
        return Self.pickOrder.first { model.elementRects[$0]?.insetBy(dx: -6, dy: -6).contains(spot) ?? false }
    }

    /// Picks the element under the pointer and collects what it can line up with: the card's
    /// centre and edges, the other parts' edges and centres, and its own place in the template.
    private func begin(at point: CGPoint, scale: CGFloat) -> ActiveDrag? {
        guard let element = element(at: point, scale: scale), let rect = model.elementRects[element] else { return nil }
        var xs: [CGFloat] = [], ys: [CGFloat] = []
        let card = model.cardRect
        if !card.isEmpty {
            xs += [card.minX, card.midX, card.maxX]
            ys += [card.minY, card.midY, card.maxY]
        }
        for (other, r) in model.elementRects where other != element {
            xs += [r.minX, r.midX, r.maxX]
            ys += [r.minY, r.midY, r.maxY]
        }
        let offset = model.options.offsets[element] ?? CardOffset()
        let home = rect.offsetBy(dx: -offset.x, dy: -offset.y)
        xs += [home.minX, home.midX, home.maxX]
        ys += [home.minY, home.midY, home.maxY]
        hovered = nil
        return ActiveDrag(element: element, startRect: rect, xTargets: xs, yTargets: ys, rect: rect)
    }

    /// The smallest shift that puts one of `edges` on one of `targets`, and every target line
    /// the element then sits on.
    private static func snap(_ edges: [CGFloat], to targets: [CGFloat], within reach: CGFloat) -> (shift: CGFloat, lines: [CGFloat])? {
        var best: CGFloat?
        for edge in edges {
            for target in targets where abs(target - edge) <= reach && abs(target - edge) < abs(best ?? .infinity) {
                best = target - edge
            }
        }
        guard let shift = best else { return nil }
        var lines: [CGFloat] = []
        for target in targets where edges.contains(where: { abs($0 + shift - target) < 0.5 }) {
            if !lines.contains(where: { abs($0 - target) < 0.5 }) { lines.append(target) }
        }
        return (shift, lines)
    }
}

/// The card exactly as it will export, on a checkerboard that shows its transparency.
struct CardPreviewView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            if let image = model.preview {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(image.size, contentMode: .fit)
                    .background(Checkerboard().clipShape(RoundedRectangle(cornerRadius: 4)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
                    .overlay { ElementDragLayer() }
                    .overlay(alignment: .bottomTrailing) { dragOutHandle(image) }
                    .padding(24)
                    .opacity(model.isLoading ? 0.4 : 1)
            } else if model.isLoading {
                ProgressView("Loading the article…")
            } else {
                ContentUnavailableView {
                    Label("No Card Yet", systemImage: "rectangle.on.rectangle.angled")
                } description: {
                    Text("Paste or drop an article link to make a card.")
                } actions: {
                    Button("Paste Link") { model.pasteLink() }
                    Button("Type the Fields by Hand") { model.startManual() }
                }
            }
        }
    }
}

private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 10
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.78)))
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : cell
                while x < size.width {
                    context.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(Color(white: 0.66)))
                    x += cell * 2
                }
                y += cell
                row += 1
            }
        }
    }
}

/// Theme, checkboxes and the editable fields.
extension CardPreviewView {
    /// Dragging inside the card moves its parts, so dragging the finished card out to the
    /// video editor starts from this handle instead.
    func dragOutHandle(_ image: NSImage) -> some View {
        Label("Drag Card Out", systemImage: "arrow.up.forward.app")
            .font(.caption)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.separator))
            .padding(8)
            .onDrag {
                guard let file = model.previewFile, let provider = NSItemProvider(contentsOf: file) else { return NSItemProvider() }
                provider.suggestedName = file.deletingPathExtension().lastPathComponent
                return provider
            } preview: {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 240)
            }
            .help("Drag from here into your video editor, or press Return to export the card.")
    }
}

struct OptionsPanel: View {
    @EnvironmentObject private var model: AppModel

    private var card: PreparedCard? { model.card }

    var body: some View {
        Form {
            Section("Card") {
                Picker("Theme", selection: model.theme) {
                    Text("Light").tag(CardTheme.light)
                    Text("Dark").tag(CardTheme.dark)
                }
                .pickerStyle(.segmented)

                Toggle("Subhead", isOn: model.showSubhead)
                    .toggleStyle(.checkbox)
                    .disabled(card?.article.subhead.isEmpty ?? true)
                note(model.showSubhead.wrappedValue ? model.subheadMessage : "")

                Toggle("Article image", isOn: model.showImage)
                    .toggleStyle(.checkbox)
                    .disabled(card?.image == nil)
                note(card?.image == nil ? (card?.imageNote ?? "") : "")

                Toggle("Photo credit", isOn: model.showCredit)
                    .toggleStyle(.checkbox)
                    .disabled(!model.showImage.wrappedValue || card?.image == nil)

                // Shapes apply to cards with an image; a text-only card is always 16:9.
                Group {
                    Picker("Card shape", selection: model.cardShape) {
                        ForEach(CardShape.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("Photo shape", selection: model.photoShape) {
                        ForEach(PhotoShape.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!model.showImage.wrappedValue || card?.image == nil)
            }

            Section("Alignment") {
                ForEach(visibleElements, id: \.self) { element in
                    Picker(element.label, selection: model.alignment(element)) {
                        Image(systemName: "text.alignleft").accessibilityLabel("Left").tag(CardAlignment.left)
                        Image(systemName: "text.aligncenter").accessibilityLabel("Center").tag(CardAlignment.center)
                        Image(systemName: "text.alignright").accessibilityLabel("Right").tag(CardAlignment.right)
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section("Fonts and Sizes") {
                ForEach(visibleTextElements, id: \.self) { typeControls($0) }
            }

            if model.hasMovedElements {
                Section {
                    HStack {
                        Text("Some parts have been moved.").font(.callout)
                        Spacer()
                        Button("Reset Positions") { model.resetPositions() }
                    }
                }
            }

            Section("Text") {
                field("Headline", "headline", lines: 2...4, message: model.headlineMessage)
                field("Subhead", "subhead", lines: 2...5)
                field("Byline", "byline", lines: 1...2)
                field("Date", "date", lines: 1...1)
                if model.showImage.wrappedValue {
                    field("Photo credit", "credit", lines: 1...2,
                          message: (card?.article.credit.isEmpty ?? true) ? "No credit was found. Type one, or leave it empty." : "", isProblem: false)
                }
            }

            Section("Publication") {
                field("Name", "publication", lines: 1...1)
                LabeledContent("Logo") {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(logoSummary).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                        if card?.publication != nil, card?.freshLogo == nil, card?.article.url != nil {
                            Button("Pull Again from Page") { model.repullLogo() }.controlSize(.small)
                        }
                    }
                }
                ForEach(model.logoMessages, id: \.self) { note($0, isProblem: false) }
                LabeledContent("Headline font") { Text(card?.headlineFont.summary ?? "").foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
                LabeledContent("Text font") { Text(card?.bodyFont.summary ?? "").foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
                if model.canSaveToLibrary, let domain = card?.article.domain {
                    HStack {
                        Text(card?.freshLogo != nil ? "Save this logo and these fonts for \(domain)?" : "Save these fonts for \(domain)?")
                            .font(.callout)
                        Spacer()
                        Button("Save") { model.saveToLibrary() }
                            .help("Save to the library (Command-S)")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(card == nil)
    }

    private var logoSummary: String {
        guard let card else { return "" }
        if let fresh = card.freshLogo { return "Pulled from the \(fresh.sourceLabel). Not saved yet." }
        if card.logoForLight != nil || card.logoForDark != nil { return "Saved logo for \(card.article.domain)" }
        return "None"
    }

    @ViewBuilder
    private func field(_ label: String, _ name: String, lines: ClosedRange<Int>, message: String = "", isProblem: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: model.field(name), axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .lineLimit(lines)
            if model.isAIFilled(name) {
                Label("Filled in by AI. Check it before exporting.", systemImage: "sparkles")
                    .font(.caption).foregroundStyle(.orange)
            }
            note(message, isProblem: isProblem)
        }
    }

    @ViewBuilder
    private func typeControls(_ element: CardElement) -> some View {
        let size = model.size(element)
        VStack(alignment: .leading, spacing: 6) {
            Picker(element.label, selection: model.font(element)) {
                Text(model.automaticFont(element).isEmpty ? "Automatic" : "Automatic (\(model.automaticFont(element)))").tag("")
                Divider()
                ForEach(AppModel.fontFamilies, id: \.self) { Text($0).tag($0) }
            }
            HStack(spacing: 8) {
                Slider(value: size, in: element.sizeRange)
                    .accessibilityLabel("\(element.label) size")
                Text("\(Int(size.wrappedValue.rounded()))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 30, alignment: .trailing)
                Button("Auto") { model.useAutomaticSize(element) }
                    .controlSize(.small)
                    .disabled(!model.hasPickedSize(element))
                    .help("Back to the size the card picks")
            }
        }
    }

    private var visibleTextElements: [CardElement] { visibleElements.filter(CardElement.text.contains) }

    /// Only the parts that are on the card get controls.
    private var visibleElements: [CardElement] {
        CardElement.allCases.filter { element in
            switch element {
            case .image: return model.showImage.wrappedValue && card?.image != nil
            case .subhead: return model.showSubhead.wrappedValue && !(card?.article.subhead.isEmpty ?? true)
            case .credit: return model.showImage.wrappedValue && model.showCredit.wrappedValue && card?.image != nil
            default: return true
            }
        }
    }

    @ViewBuilder
    private func note(_ text: String, isProblem: Bool = true) -> some View {
        if !text.isEmpty {
            Label(text, systemImage: isProblem ? "exclamationmark.triangle" : "info.circle")
                .font(.caption)
                .foregroundStyle(isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
