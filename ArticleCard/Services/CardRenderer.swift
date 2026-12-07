import AppKit
import WebKit

public enum RenderError: LocalizedError {
    case templateMissing(String)
    case snapshotFailed
    case loadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .templateMissing(let name): return "The card template file \(name) is missing."
        case .snapshotFailed: return "The card could not be drawn."
        case .loadFailed(let why): return "The card template failed to load: \(why)"
        }
    }
}

/// Fills the HTML template and photographs it in a locked-down web view:
/// page JavaScript off, no network, nothing persisted.
@MainActor
public final class CardRenderer: NSObject, WKNavigationDelegate {
    public static let pixelWidth = 3200
    public static let pixelHeight = 1800

    /// PSD layers, bottom to top. `id` matches `layer-<id>` in the template.
    public static let layers: [(id: String, name: String)] = [
        ("background", "Card background"),
        ("logo", "Logo"),
        ("headline", "Headline"),
        ("subhead", "Subhead"),
        ("image", "Article image"),
        ("credit", "Photo credit"),
        ("meta", "Byline and date"),
    ]

    public struct Output {
        public let image: CGImage
        public let png: Data
        /// The subhead was asked for but left out because space ran out.
        public let droppedSubhead: Bool
        public let headlineSize: Int
        public let headlineTruncated: Bool
    }

    public struct Layer {
        public let name: String
        public let image: CGImage
    }

    private var webView: WKWebView?
    private var window: NSWindow?
    private var loading: CheckedContinuation<Void, Error>?
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private static var blockNetwork: WKContentRuleList?

    public override init() { super.init() }

    // MARK: - Public

    public func render(_ content: CardContent, options: CardOptions) async throws -> Output {
        await lock()
        defer { unlock() }
        let fit = try await load(content, options)
        let image = try await snapshot()
        guard let png = ImageTools.pngData(image) else { throw RenderError.snapshotFailed }
        return Output(image: image, png: png, droppedSubhead: fit.droppedSubhead,
                      headlineSize: fit.size, headlineTruncated: fit.truncated)
    }

    /// The flat card plus one image per element, for the PSD export.
    public func renderLayers(_ content: CardContent, options: CardOptions) async throws -> (composite: CGImage, layers: [Layer]) {
        await lock()
        defer { unlock() }
        _ = try await load(content, options)
        let composite = try await snapshot()
        var layers: [Layer] = []
        for layer in Self.layers {
            let present = try await js("""
                (function(){var e=document.querySelector('.layer-\(layer.id)');
                return !!e && getComputedStyle(e).display!=='none';})()
                """) as? Bool ?? false
            guard present else { continue }
            _ = try await js("document.body.dataset.only='\(layer.id)'; true")
            layers.append(Layer(name: layer.name, image: try await snapshot()))
        }
        _ = try await js("delete document.body.dataset.only; true")
        return (composite, layers)
    }

    /// The filled template. Every value from the article is escaped.
    public nonisolated static func html(_ content: CardContent, options: CardOptions) throws -> String {
        guard let template = try? CardResources.text("card.html") else { throw RenderError.templateMissing("card.html") }
        guard let css = try? CardResources.text("card.css") else { throw RenderError.templateMissing("card.css") }

        let showImage = options.showImage && content.image != nil
        var values: [String: String] = [
            "theme": options.theme.rawValue,
            "layout": showImage ? "has-image" : "text-only",
            "headline": content.headline.trimmingCharacters(in: .whitespacesAndNewlines),
            "subhead": options.showSubhead ? content.subhead.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            "byline": content.byline.trimmingCharacters(in: .whitespacesAndNewlines),
            "date": content.date.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        values["meta"] = values["byline"]! + values["date"]!
        if let logo = content.logo, let mime = ImageTools.sniffType(logo), mime != "image/svg+xml" {
            values["logo"] = ImageTools.dataURI(logo, mime: mime)
        } else {
            values["logoText"] = content.publicationName
        }
        if showImage, let image = content.image, let mime = ImageTools.sniffType(image), mime != "image/svg+xml" {
            values["image"] = ImageTools.dataURI(image, mime: mime)
            values["credit"] = options.showCredit ? content.credit.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        }

        let h = content.headlineFont, b = content.bodyFont
        let fonts = """
            \(h.css)
            \(b.css)
            :root {
              --headline-font: "\(cssName(h.family))", Georgia, "Times New Roman", serif;
              --headline-weight: \(max(100, min(900, h.weight)));
              --headline-style: \(h.italic ? "italic" : "normal");
              --body-font: "\(cssName(b.family))", "Helvetica Neue", Helvetica, Arial, sans-serif;
              --body-weight: \(max(100, min(900, b.weight)));
            }
            """
        return Template.fill(template, values: values, raw: ["css": css, "fonts": fonts])
    }

    /// Font names go into CSS, so keep only harmless characters.
    public nonisolated static func cssName(_ family: String) -> String {
        String(family.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" || $0 == "_"
        })
    }

    // MARK: - Web view

    private struct Fit: Decodable {
        var size: Int
        var droppedSubhead: Bool
        var truncated: Bool
    }

    private func load(_ content: CardContent, _ options: CardOptions) async throws -> Fit {
        let html = try Self.html(content, options: options)
        let view = try await preparedWebView()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            loading = c
            view.loadHTMLString(html, baseURL: nil)
        }
        // Embedded fonts decode asynchronously; wait so the text is measured in the right face.
        _ = try? await view.callAsyncJavaScript("await document.fonts.ready; return true;", contentWorld: .page)
        let json = try await js(Self.fitScript) as? String ?? ""
        return (try? JSONDecoder().decode(Fit.self, from: Data(json.utf8)))
            ?? Fit(size: 0, droppedSubhead: false, truncated: false)
    }

    private func preparedWebView() async throws -> WKWebView {
        if let webView { return webView }
        if Self.blockNetwork == nil {
            let rules = ["^https?:", "^wss?:", "^ftp:", "^file:"]
                .map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }
                .joined(separator: ",")
                .wrapped("[", "]")
            Self.blockNetwork = try? await WKContentRuleListStore.default()
                .compileContentRuleList(forIdentifier: "articlecard-block-network", encodedContentRuleList: rules)
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if let rules = Self.blockNetwork { config.userContentController.add(rules) }

        // Lay the page out so the snapshot comes out at exactly 3200 x 1800 device pixels.
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let size = NSSize(width: CGFloat(Self.pixelWidth) / scale, height: CGFloat(Self.pixelHeight) / scale)
        let view = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        view.navigationDelegate = self
        view.appearance = NSAppearance(named: .aqua)
        view.setValue(false, forKey: "drawsBackground")
        view.underPageBackgroundColor = .clear
        view.pageZoom = 2 / scale

        // An off-screen window keeps WebKit painting without anything appearing on screen.
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.contentView = view
        self.window = window
        self.webView = view
        return view
    }

    private func snapshot() async throws -> CGImage {
        guard let view = webView else { throw RenderError.snapshotFailed }
        let config = WKSnapshotConfiguration()
        config.rect = view.bounds
        config.afterScreenUpdates = true
        let image = try await view.takeSnapshot(configuration: config)
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { throw RenderError.snapshotFailed }
        if cg.width == Self.pixelWidth && cg.height == Self.pixelHeight { return cg }
        guard let fixed = ImageTools.resized(cg, width: Self.pixelWidth, height: Self.pixelHeight) else { throw RenderError.snapshotFailed }
        return fixed
    }

    private func js(_ script: String) async throws -> Any? {
        guard let view = webView else { throw RenderError.snapshotFailed }
        return try await view.evaluateJavaScript(script)
    }

    // MARK: - WKNavigationDelegate

    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Only the template itself may load. Nothing in it can navigate anywhere.
        let url = navigationAction.request.url?.absoluteString ?? "about:blank"
        return (navigationAction.navigationType == .other && url == "about:blank") ? .allow : .cancel
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading?.resume()
        loading = nil
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading?.resume(throwing: RenderError.loadFailed(error.localizedDescription))
        loading = nil
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loading?.resume(throwing: RenderError.loadFailed(error.localizedDescription))
        loading = nil
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loading?.resume(throwing: RenderError.loadFailed("the renderer stopped"))
        loading = nil
        self.webView = nil
        self.window = nil
    }

    // MARK: - One render at a time

    private func lock() async {
        if !locked { locked = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func unlock() {
        if waiters.isEmpty { locked = false } else { waiters.removeFirst().resume() }
    }

    // MARK: - Auto-fit

    /// Run by the app, not by the page. Shrinks the headline until it fits its line limit and
    /// the card, drops the subhead if space still runs out, then lets CSS truncate.
    private static let fitScript = #"""
    (function () {
      var root = document.documentElement, body = document.body;
      var h = document.getElementById('headline'), sub = document.getElementById('subhead');
      var main = document.querySelector('.main'), stack = document.querySelector('.stack');
      if (!h || !main || !stack) return JSON.stringify({ size: 0, droppedSubhead: false, truncated: false });
      var cs = getComputedStyle(body);
      var num = function (name, fallback) { var v = parseFloat(cs.getPropertyValue(name)); return isNaN(v) ? fallback : v; };
      var maxSize = num('--headline-max', 80), minSize = num('--headline-min', 36), maxLines = num('--headline-lines', 4);
      var lines = function () {
        return Math.round(h.getBoundingClientRect().height / parseFloat(getComputedStyle(h).lineHeight));
      };
      var room = function () { var s = getComputedStyle(main); return main.clientHeight - parseFloat(s.paddingTop) - parseFloat(s.paddingBottom); };
      var fitsAt = function (size) {
        root.style.setProperty('--headline-size', size + 'px');
        return lines() <= maxLines && stack.offsetHeight <= room() + 0.5;
      };
      var search = function () {
        for (var s = maxSize; s >= minSize; s -= 2) { if (fitsAt(s)) return s; }
        return 0;
      };
      h.style.webkitLineClamp = 'none';
      var dropped = false, truncated = false;
      var size = search();
      if (!size && sub) { sub.style.display = 'none'; dropped = true; size = search(); }
      h.style.webkitLineClamp = '';
      if (!size) {
        size = minSize; truncated = true;
        root.style.setProperty('--headline-size', size + 'px');
        var n = maxLines;
        body.style.setProperty('--headline-lines', n);
        while (n > 1 && stack.offsetHeight > room() + 0.5) { n -= 1; body.style.setProperty('--headline-lines', n); }
      }
      return JSON.stringify({ size: size, droppedSubhead: dropped, truncated: truncated });
    })()
    """#
}

private extension String {
    func wrapped(_ open: String, _ close: String) -> String { open + self + close }
}
