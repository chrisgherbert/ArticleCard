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
    /// Export scale: the template is laid out in CSS pixels and photographed at twice that.
    public static let exportScale = 2
    /// Size of the card being drawn, in exported pixels. Read from the template's canvas.
    private var pixelSize = (width: 3200, height: 1800)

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
        /// Where each element ended up, in template pixels from the top left of the canvas.
        public let rects: [CardElement: CGRect]
        /// The card itself, inside the canvas.
        public let cardRect: CGRect
        /// The text size each element was drawn at, in template pixels.
        public let sizes: [CardElement: Double]
        /// The canvas in template pixels (the image is this at `exportScale`).
        public let canvas: CGSize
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
        var rects: [CardElement: CGRect] = [:], sizes: [CardElement: Double] = [:]
        for element in CardElement.allCases {
            if let r = fit.rects?[element.rawValue], r.count == 4 { rects[element] = CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) }
            if let s = fit.sizes?[element.rawValue] { sizes[element] = s }
        }
        return Output(image: image, png: png, droppedSubhead: fit.droppedSubhead,
                      headlineSize: fit.size, headlineTruncated: fit.truncated, rects: rects,
                      cardRect: (fit.rects?["card"]).flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil } ?? .zero,
                      sizes: sizes,
                      canvas: CGSize(width: image.width / Self.exportScale, height: image.height / Self.exportScale))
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
            "shape": (showImage ? options.cardShape : .wide).rawValue,
            "photo": (showImage ? options.photoShape : .full).rawValue,
            "align": options.alignments.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { "align-\($0.key.rawValue)-\($0.value.rawValue)" }.joined(separator: " "),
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
            html:root {
              --photo-natural: \(String(format: "%.4f", photoRatio(showImage ? content.image : nil)));
            \(overrides(options))
            }
            \(offsets(options))
            """
        return Template.fill(template, values: values, raw: ["css": css, "fonts": fonts])
    }

    /// Fonts and sizes picked by hand, as CSS variables the template reads.
    private nonisolated static func overrides(_ options: CardOptions) -> String {
        var lines: [String] = []
        for element in CardElement.text {
            if let size = options.sizes[element], size.isFinite {
                let range = element.sizeRange
                lines.append("--\(element.rawValue)-size\(element == .headline ? "-fixed" : ""): \(String(format: "%.1f", min(max(size, range.lowerBound), range.upperBound)))px;")
            }
            if let family = options.fonts[element].map(cssName), !family.isEmpty {
                let fallback = element == .headline ? "Georgia, serif" : "\"Helvetica Neue\", Helvetica, Arial, sans-serif"
                lines.append("--\(element.rawValue)-font: \"\(family)\", \(fallback);")
            }
        }
        return lines.joined(separator: "\n  ")
    }

    /// Elements the person dragged: each is shifted from where the template puts it.
    private nonisolated static func offsets(_ options: CardOptions) -> String {
        options.offsets.filter { !$0.value.isZero && $0.value.x.isFinite && $0.value.y.isFinite }
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { ".layer-\($0.key.rawValue) { translate: \(String(format: "%.1f", $0.value.x))px \(String(format: "%.1f", $0.value.y))px; }" }
            .joined(separator: "\n")
    }

    /// Width divided by height of the article photo, so the template can show all of it.
    private nonisolated static func photoRatio(_ data: Data?) -> Double {
        guard let data, let image = ImageTools.cgImage(from: data), image.height > 0 else { return 1.5 }
        return min(max(Double(image.width) / Double(image.height), 0.4), 4)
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
        var rects: [String: [Double]]?
        var sizes: [String: Double]?
    }

    private func load(_ content: CardContent, _ options: CardOptions) async throws -> Fit {
        let html = try Self.html(content, options: options)
        let view = try await preparedWebView()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            loading = c
            view.loadHTMLString(html, baseURL: nil)
        }
        try await matchCanvas(view)
        // Embedded fonts decode asynchronously; wait so the text is measured in the right face.
        _ = try? await view.callAsyncJavaScript("await document.fonts.ready; return true;", contentWorld: .page)
        let json = try await js(Self.fitScript) as? String ?? ""
        return (try? JSONDecoder().decode(Fit.self, from: Data(json.utf8)))
            ?? Fit(size: 0, droppedSubhead: false, truncated: false)
    }

    /// The template decides how big the card is (card.css sets the canvas per shape), so the
    /// web view is resized to the canvas before anything is measured or photographed.
    private func matchCanvas(_ view: WKWebView) async throws {
        let json = try await js("""
            (function(){var c=document.querySelector('.canvas');
            return JSON.stringify(c?[c.offsetWidth,c.offsetHeight]:[]);})()
            """) as? String ?? "[]"
        let size = (try? JSONDecoder().decode([Int].self, from: Data(json.utf8))) ?? []
        guard size.count == 2, (200...4000).contains(size[0]), (200...4000).contains(size[1]) else {
            throw RenderError.loadFailed("the template has no usable .canvas size")
        }
        pixelSize = (size[0] * Self.exportScale, size[1] * Self.exportScale)
        let points = NSSize(width: CGFloat(size[0]) * view.pageZoom, height: CGFloat(size[1]) * view.pageZoom)
        guard view.frame.size != points else { return }
        window?.setContentSize(points)
        view.frame = NSRect(origin: .zero, size: points)
        view.layoutSubtreeIfNeeded()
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

        // One CSS pixel becomes exactly two device pixels, whatever the screen's own scale.
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let size = NSSize(width: CGFloat(pixelSize.width) / scale, height: CGFloat(pixelSize.height) / scale)
        let view = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        view.navigationDelegate = self
        view.appearance = NSAppearance(named: .aqua)
        view.setValue(false, forKey: "drawsBackground")
        view.underPageBackgroundColor = .clear
        view.pageZoom = CGFloat(Self.exportScale) / scale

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
        if cg.width == pixelSize.width && cg.height == pixelSize.height { return cg }
        guard let fixed = ImageTools.resized(cg, width: pixelSize.width, height: pixelSize.height) else { throw RenderError.snapshotFailed }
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
      // A size picked by hand is kept as asked: the headline takes as many lines as there is
      // room for, the subhead goes if it is in the way, and only then is the headline cut short.
      var fixed = num('--headline-size-fixed', 0);
      if (fixed > 0) {
        size = fixed; dropped = false;
        if (sub) sub.style.display = '';
        root.style.setProperty('--headline-size', size + 'px');
        h.style.webkitLineClamp = 'none';
        var natural = lines(), keep = natural;
        if (sub && stack.offsetHeight > room() + 0.5) { sub.style.display = 'none'; dropped = true; }
        h.style.webkitLineClamp = '';
        body.style.setProperty('--headline-lines', keep);
        while (keep > 1 && stack.offsetHeight > room() + 0.5) { keep -= 1; body.style.setProperty('--headline-lines', keep); }
        truncated = keep < natural;
      }
      var rects = {}, sizes = {};
      ['logo', 'headline', 'subhead', 'image', 'credit', 'meta'].forEach(function (id) {
        var e = document.querySelector('.layer-' + id);
        if (!e || getComputedStyle(e).display === 'none') return;
        var r = e.getBoundingClientRect();
        rects[id] = [r.left, r.top, r.width, r.height];
        sizes[id] = parseFloat(getComputedStyle(e).fontSize);
      });
      var card = document.querySelector('.card');
      if (card) { var c = card.getBoundingClientRect(); rects.card = [c.left, c.top, c.width, c.height]; }
      return JSON.stringify({ size: Math.round(size), droppedSubhead: dropped, truncated: truncated, rects: rects, sizes: sizes });
    })()
    """#
}

private extension String {
    func wrapped(_ open: String, _ close: String) -> String { open + self + close }
}
