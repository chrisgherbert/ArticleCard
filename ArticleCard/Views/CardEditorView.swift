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
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .background(Checkerboard().clipShape(RoundedRectangle(cornerRadius: 4)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
                    .padding(24)
                    .opacity(model.isLoading ? 0.4 : 1)
                    // Drag the finished card straight into the video editor.
                    .onDrag {
                        guard let file = model.previewFile, let provider = NSItemProvider(contentsOf: file) else { return NSItemProvider() }
                        provider.suggestedName = file.deletingPathExtension().lastPathComponent
                        return provider
                    } preview: {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 240)
                    }
                    .help("Drag the card into your video editor, or press Return to export it.")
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
    private func note(_ text: String, isProblem: Bool = true) -> some View {
        if !text.isEmpty {
            Label(text, systemImage: isProblem ? "exclamationmark.triangle" : "info.circle")
                .font(.caption)
                .foregroundStyle(isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
