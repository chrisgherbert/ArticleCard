import SwiftUI
import ArticleCardCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var updates: UpdateController
    @AppStorage(AppSettings.neverUseAIKey) private var neverUseAI = true
    @AppStorage(AppSettings.exportBothKey) private var exportBoth = false
    @State private var keyDraft = ""
    @State private var hasKey = KeychainStore.hasAPIKey
    @State private var onDevice = false
    @State private var keyMessage = ""

    var body: some View {
        Form {
            Section("Export") {
                Toggle("Export the PNG and the PSD together", isOn: $exportBoth)
                Text("Both files are saved under the same name in a folder you choose.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("AI Fallback") {
                Toggle("Never use AI", isOn: $neverUseAI)
                Text("Making a card needs no AI. When this is off, AI is used only to fill a headline, byline or date the page left empty, and those fields are marked so you can check them.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LabeledContent("On this Mac") {
                    Text(onDevice ? "Apple Intelligence is available. It is tried first; nothing leaves the Mac."
                                  : "Apple's on-device model is not available on this Mac.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
                LabeledContent("Claude API key") {
                    VStack(alignment: .trailing, spacing: 6) {
                        if hasKey {
                            HStack {
                                Label("Saved in your Keychain", systemImage: "checkmark.seal").foregroundStyle(.secondary)
                                Button("Remove") {
                                    KeychainStore.setAPIKey("")
                                    hasKey = KeychainStore.hasAPIKey
                                }
                            }
                        } else {
                            HStack {
                                SecureField("", text: $keyDraft, prompt: Text("Optional"))
                                    .frame(width: 220)
                                Button("Save") {
                                    keyMessage = KeychainStore.setAPIKey(keyDraft) ? "" : "The key could not be saved to the Keychain."
                                    keyDraft = ""
                                    hasKey = KeychainStore.hasAPIKey
                                }
                                .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }
                        if !keyMessage.isEmpty { Text(keyMessage).font(.caption).foregroundStyle(.red) }
                    }
                }
                Text("Used only when a field is still empty after the on-device step. It is sent the top of the article, not the whole page. The key is stored in your Keychain and nowhere else.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(false)

            Section("Library") {
                HStack {
                    Button("Import Library…") { model.importLibrary() }
                    Button("Export Library…") { model.exportLibrary() }
                    Spacer()
                }
                Text("Share saved logos and fonts with the team as one file. Article images are never saved.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Updates") {
                if updates.isConfigured {
                    Toggle("Check for updates automatically", isOn: Binding(get: { updates.automaticallyChecks }, set: { updates.automaticallyChecks = $0 }))
                    Button("Check Now…") { updates.checkForUpdates() }.disabled(!updates.canCheckForUpdates)
                } else {
                    Text("This build has no update feed, so it does not check for updates.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .task { onDevice = await OnDeviceProvider().isAvailable() }
    }
}
