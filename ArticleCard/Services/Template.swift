import Foundation

/// Locates the template files, whether running from the app bundle or from `swift build`.
public enum CardResources {
    public static func url(_ name: String) -> URL {
        if let inApp = Bundle.main.resourceURL?.appendingPathComponent(name),
           FileManager.default.fileExists(atPath: inApp.path) {
            return inApp
        }
        // The package's resource bundle is laid out differently by different toolchains
        // (flat with the Command Line Tools, Contents/Resources with Xcode).
        let module = Bundle.module
        let places = [module.resourceURL, module.bundleURL].compactMap { $0?.appendingPathComponent("Resources") }
        return (places.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) } ?? places[0])
            .appendingPathComponent(name)
    }

    public static func text(_ name: String) throws -> String {
        try String(contentsOf: url(name), encoding: .utf8)
    }
}

/// A very small template filler.
///
/// - `{{#name}}…{{/name}}` is kept only when `name` has a non-empty value.
/// - `{{name}}` inserts the value HTML-escaped.
/// - `{{{name}}}` inserts a value from `raw` unescaped. Only the app's own CSS goes there.
///
/// Values are inserted in a single pass, so text from a web page can never be
/// re-read as template syntax or as markup.
public enum Template {
    public static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(ch)
            }
        }
        return out
    }

    public static func fill(_ template: String, values: [String: String], raw: [String: String] = [:]) -> String {
        var text = template
        // Sections first, on the template only. Repeat to handle nesting.
        let section = try! NSRegularExpression(pattern: #"\{\{#(\w+)\}\}([\s\S]*?)\{\{/\1\}\}"#)
        for _ in 0..<4 {
            let ns = text as NSString
            let matches = section.matches(in: text, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty { break }
            var out = ""
            var cursor = 0
            for m in matches {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                let name = ns.substring(with: m.range(at: 1))
                if !(values[name] ?? "").isEmpty { out += ns.substring(with: m.range(at: 2)) }
                cursor = m.range.location + m.range.length
            }
            out += ns.substring(from: cursor)
            text = out
        }
        // Then values, in one pass.
        let token = try! NSRegularExpression(pattern: #"\{\{\{(\w+)\}\}\}|\{\{(\w+)\}\}"#)
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for m in token.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            if m.range(at: 1).location != NSNotFound {
                out += raw[ns.substring(with: m.range(at: 1))] ?? ""
            } else {
                out += escape(values[ns.substring(with: m.range(at: 2))] ?? "")
            }
            cursor = m.range.location + m.range.length
        }
        out += ns.substring(from: cursor)
        return out
    }
}
