import AppKit
import WebKit

/// Draws SVG markup to a flat bitmap with WebKit, the same engine that drew it on the site.
///
/// The SVG is shown as an `<img>`, where it cannot run scripts or load anything, inside a
/// web view with JavaScript off and the network blocked.
@MainActor
final class SVGRasteriser: NSObject, WKNavigationDelegate {
    private var done: CheckedContinuation<Void, Never>?

    static func image(from svg: Data, maxSide: CGFloat = 1600) async -> CGImage? {
        await SVGRasteriser().draw(svg, maxSide: maxSide)
    }

    private func draw(_ svg: Data, maxSide: CGFloat) async -> CGImage? {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let rules = "[" + ["^https?:", "^wss?:", "^ftp:", "^file:"]
            .map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }.joined(separator: ",") + "]"
        if let list = try? await WKContentRuleListStore.default()
            .compileContentRuleList(forIdentifier: "articlecard-block-network", encodedContentRuleList: rules) {
            config.userContentController.add(list)
        }

        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 400), configuration: config)
        view.navigationDelegate = self
        view.setValue(false, forKey: "drawsBackground")
        view.underPageBackgroundColor = .clear
        let window = NSWindow(contentRect: NSRect(x: -40000, y: -40000, width: 800, height: 400),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = view
        defer { window.contentView = nil }

        let html = """
            <!DOCTYPE html><html><head><style>html,body{margin:0;background:transparent;overflow:hidden}
            img{display:block;width:100vw;height:100vh}</style></head>
            <body><img id="i" src="data:image/svg+xml;base64,\(svg.base64EncodedString())"></body></html>
            """
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            done = c
            view.loadHTMLString(html, baseURL: nil)
        }
        guard let size = try? await view.evaluateJavaScript("var i=document.getElementById('i'); [i.naturalWidth, i.naturalHeight]") as? [Double],
              size.count == 2, size[0] > 0, size[1] > 0 else { return nil }

        // Resize the view to the artwork's shape, with the longest side at `maxSide` pixels.
        let factor = maxSide / CGFloat(max(size[0], size[1])) / scale
        let points = NSSize(width: max(1, (CGFloat(size[0]) * factor).rounded()), height: max(1, (CGFloat(size[1]) * factor).rounded()))
        window.setContentSize(points)
        view.frame = NSRect(origin: .zero, size: points)
        _ = try? await view.evaluateJavaScript("document.body.offsetWidth")       // force a layout pass

        let snap = WKSnapshotConfiguration()
        snap.rect = view.bounds
        snap.afterScreenUpdates = true
        guard let image = try? await view.takeSnapshot(configuration: snap) else { return nil }
        var rect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = navigationAction.request.url?.absoluteString ?? "about:blank"
        return (navigationAction.navigationType == .other && url == "about:blank") ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { done?.resume(); done = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { done?.resume(); done = nil }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { done?.resume(); done = nil }
}
