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

/// Lets each part of the card be dragged to a new place. Sits exactly over the preview image.
private struct ElementDragLayer: View {
    @EnvironmentObject private var model: AppModel
    @State private var hovered: CardElement?
    @State private var dragging: CardElement?

    /// Smaller things first, so the credit under the photo can be picked on its own.
    private static let pickOrder: [CardElement] = [.credit, .logo, .subhead, .headline, .image, .meta]

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / max(model.canvasSize.width, 1)
            ZStack(alignment: .topLeading) {
                Color.clear
                if let element = dragging ?? hovered, let rect = model.elementRects[element] {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: dragging == nil ? [5, 4] : []))
                        .frame(width: rect.width * scale + 8, height: rect.height * scale + 8)
                        .offset(x: rect.minX * scale - 4, y: rect.minY * scale - 4)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard dragging == nil else { return }
                if case .active(let point) = phase { hovered = element(at: point, scale: scale) } else { hovered = nil }
            }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { drag in
                        if dragging == nil { dragging = element(at: drag.startLocation, scale: scale) }
                        guard let dragging else { return }
                        model.move(dragging, by: CGSize(width: drag.translation.width / scale, height: drag.translation.height / scale))
                    }
                    .onEnded { _ in
                        if let dragging { model.finishMove(dragging) }
                        dragging = nil
                    }
            )
            .help("Drag the logo, headline, subhead, photo, credit or byline to move it.")
        }
    }

    private func element(at point: CGPoint, scale: CGFloat) -> CardElement? {
        let spot = CGPoint(x: point.x / scale, y: point.y / scale)
        return Self.pickOrder.first { model.elementRects[$0]?.insetBy(dx: -6, dy: -6).contains(spot) ?? false }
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

                Toggle("Center logo", isOn: model.centerLogo)
                    .toggleStyle(.checkbox)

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

    /// Only the text that is on the card gets controls.
    private var visibleTextElements: [CardElement] {
        CardElement.text.filter { element in
            switch element {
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
