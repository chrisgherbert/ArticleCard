import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

/// Self-update through Sparkle. Every update must carry a valid EdDSA signature made with the
/// project's private key, or Sparkle refuses it.
///
/// The updater only starts when the app was built with a feed address and a public key
/// (`SUFeedURL` and `SUPublicEDKey` in Info.plist, set by `scripts/build-app.sh`).
@MainActor
final class UpdateController: ObservableObject {
    @Published private(set) var canCheckForUpdates = false

    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    private var observation: NSKeyValueObservation?
    #endif

    init() {
        #if canImport(Sparkle)
        let info = Bundle.main.infoDictionary ?? [:]
        guard let feed = info["SUFeedURL"] as? String, feed.hasPrefix("https://"),
              let key = info["SUPublicEDKey"] as? String, !key.isEmpty else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            let value = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheckForUpdates = value }
        }
        #endif
    }

    var isConfigured: Bool {
        #if canImport(Sparkle)
        return controller != nil
        #else
        return false
        #endif
    }

    var automaticallyChecks: Bool {
        get {
            #if canImport(Sparkle)
            return controller?.updater.automaticallyChecksForUpdates ?? false
            #else
            return false
            #endif
        }
        set {
            #if canImport(Sparkle)
            controller?.updater.automaticallyChecksForUpdates = newValue
            objectWillChange.send()
            #endif
        }
    }

    func checkForUpdates() {
        #if canImport(Sparkle)
        controller?.checkForUpdates(nil)
        #endif
    }
}
