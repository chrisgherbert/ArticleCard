import SwiftUI
import UniformTypeIdentifiers
import ArticleCardCore

/// A standard source list: one row per saved publication, with its logo and name.
struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @State private var renaming: String?
    @State private var draftName = ""
    @FocusState private var nameFocused: Bool

    private var selected: Publication? { model.publications.first { $0.domain == model.selection } }

    var body: some View {
        List(selection: $model.selection) {
            Section("Publications") {
                ForEach(model.publications) { publication in
                    row(publication)
                        .tag(publication.domain)
                        .contextMenu {
                            Button("New Card by Hand") { model.startManual(domain: publication.domain) }
                            Button("Rename") { beginRename(publication) }
                            Button("Replace Logo…") { chooseLogo(for: publication) }
                            Divider()
                            Button("Remove…", role: .destructive) { model.removalCandidate = publication }
                        }
                        // Drop an image file on a row to replace its logo.
                        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                            guard let provider = providers.first else { return false }
                            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                                guard let url, let data = try? Data(contentsOf: url) else { return }
                                Task { @MainActor in model.replaceLogo(domain: publication.domain, with: data) }
                            }
                            return true
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if model.publications.isEmpty {
                ContentUnavailableView("No Saved Publications", systemImage: "newspaper",
                                       description: Text("Logos and fonts you save appear here and are reused for every later article."))
            }
        }
        .onDeleteCommand { if let selected { model.removalCandidate = selected } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if !model.libraryMessage.isEmpty {
                    Label(model.libraryMessage, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.red).padding(.horizontal, 10).padding(.vertical, 6)
                }
                Divider()
                HStack(spacing: 0) {
                    Button { model.showingAddPublication = true } label: { Image(systemName: "plus").frame(width: 28, height: 24) }
                        .help("Add a publication")
                    Button { if let selected { model.removalCandidate = selected } } label: { Image(systemName: "minus").frame(width: 28, height: 24) }
                        .disabled(selected == nil)
                        .help("Remove the selected publication")
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
            }
            .background(.bar)
        }
    }

    @ViewBuilder
    private func row(_ publication: Publication) -> some View {
        HStack(spacing: 8) {
            LogoThumbnail(data: model.library.thumbnailData(publication))
            if renaming == publication.domain {
                TextField("Name", text: $draftName)
                    .textFieldStyle(.plain)
                    .focused($nameFocused)
                    .onSubmit { commitRename(publication) }
                    .onExitCommand { renaming = nil }
                    .onChange(of: nameFocused) { _, focused in if !focused && renaming == publication.domain { commitRename(publication) } }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(publication.name).lineLimit(1)
                    Text(publication.domain).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                // A second click on the selected row's name renames it in place, as in Finder.
                .onTapGesture {
                    if model.selection == publication.domain { beginRename(publication) } else { model.selection = publication.domain }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func beginRename(_ publication: Publication) {
        draftName = publication.name
        renaming = publication.domain
        DispatchQueue.main.async { nameFocused = true }
    }

    private func commitRename(_ publication: Publication) {
        renaming = nil
        if draftName != publication.name { model.rename(publication, to: draftName) }
    }

    private func chooseLogo(for publication: Publication) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .svg, .jpeg, .webP, .gif]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        model.replaceLogo(domain: publication.domain, with: data)
    }
}

/// A logo on a neutral chip, so both dark and white artwork can be seen.
struct LogoThumbnail: View {
    let data: Data?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.55))
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit().padding(3)
            } else {
                Image(systemName: "newspaper").foregroundStyle(.white)
            }
        }
        .frame(width: 44, height: 26)
    }
}
