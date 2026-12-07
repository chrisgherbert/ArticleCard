import AppKit

/// Matches the publication's typeface without ever copying fonts from the publisher's site.
///
/// Order: the font saved for the publication, the same font installed on this Mac,
/// the same font from Google Fonts, then the closest look-alike from `lookalike-fonts.json`.
/// Font files come only from this Mac or from Google Fonts.
public final class FontResolver: @unchecked Sendable {
    public enum Role { case headline, body }

    struct LookAlikes: Decodable {
        struct Row: Decodable { var match: String; var use: String }
        var table: [Row]
        var generic: [String: String]
    }

    private let cacheFolder: URL
    private let lookAlikes: LookAlikes
    private let installed: [String: String]          // lower-case name -> real family name
    private var memory: [String: String] = [:]       // cache key -> @font-face CSS
    private let lock = NSLock()

    static let trustedHosts: Set<String> = ["fonts.googleapis.com", "fonts.gstatic.com"]
    static let maxFontBytes = 3_000_000

    public init(cacheFolder: URL) {
        self.cacheFolder = cacheFolder
        try? FileManager.default.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
        let table = (try? Data(contentsOf: CardResources.url("lookalike-fonts.json")))
            .flatMap { try? JSONDecoder().decode(LookAlikes.self, from: $0) }
        lookAlikes = table ?? LookAlikes(table: [], generic: ["serif": "Georgia", "sans-serif": "Helvetica Neue"])
        var map: [String: String] = [:]
        for family in NSFontManager.shared.availableFontFamilies where !family.hasPrefix(".") {
            map[family.lowercased()] = family
        }
        installed = map
    }

    public func resolve(wanted families: [String], weight: Int, italic: Bool, saved: String?, role: Role) async -> ResolvedFont {
        let real = families.filter { !MetadataExtractor.genericFamilies.contains($0.lowercased()) }
        let wanted = real.first ?? ""

        if let saved, !saved.isEmpty, let font = await named(saved, weight: weight, italic: italic, wanted: wanted, match: .saved) {
            return font
        }
        // The same font, on this Mac or from Google Fonts. Only the first names count:
        // later ones are the page's own fallbacks.
        if !wanted.isEmpty, let family = installedFamily(wanted) {
            return ResolvedFont(wanted: wanted, family: family, weight: weight, italic: italic, match: .installed)
        }
        if !wanted.isEmpty, let css = await googleCSS(wanted, weight: weight, italic: italic) {
            return ResolvedFont(wanted: wanted, family: Self.titleCase(wanted), weight: weight, italic: italic, match: .google, css: css)
        }
        // A look-alike for the proprietary face.
        for family in real.prefix(3) {
            let key = family.lowercased()
            if let row = lookAlikes.table.first(where: { key.contains($0.match) }),
               let font = await self.named(row.use, weight: weight, italic: italic, wanted: wanted, match: .lookAlike) {
                return font
            }
        }
        // The page's own fallback, if this Mac has it.
        for family in real.dropFirst().prefix(3) {
            if let found = installedFamily(family) {
                return ResolvedFont(wanted: wanted, family: found, weight: weight, italic: italic, match: .lookAlike)
            }
        }
        // Otherwise a sensible default.
        let generics = families.map { $0.lowercased() }
        let kind = generics.contains("sans-serif") || generics.contains("system-ui") || generics.contains("-apple-system")
            ? "sans-serif" : (generics.contains("serif") ? "serif" : (role == .headline ? "serif" : "sans-serif"))
        let family = lookAlikes.generic[kind] ?? (kind == "serif" ? "Georgia" : "Helvetica Neue")
        return ResolvedFont(wanted: wanted, family: installedFamily(family) ?? family, weight: weight, italic: italic,
                            match: wanted.isEmpty ? .system : .lookAlike)
    }

    /// A font by name: installed first, then Google Fonts.
    public func named(_ family: String, weight: Int, italic: Bool, wanted: String, match: FontMatch) async -> ResolvedFont? {
        if let real = installedFamily(family) {
            return ResolvedFont(wanted: wanted, family: real, weight: weight, italic: italic, match: match)
        }
        if let css = await googleCSS(family, weight: weight, italic: italic) {
            return ResolvedFont(wanted: wanted, family: Self.titleCase(family), weight: weight, italic: italic, match: match, css: css)
        }
        return nil
    }

    func installedFamily(_ name: String) -> String? {
        let key = name.lowercased()
        return installed[key] ?? installed[key.replacingOccurrences(of: "-", with: " ")]
    }

    static func titleCase(_ name: String) -> String {
        name.split(separator: " ").map { word -> String in
            // Leave words that already have capitals ("EB", "DM") alone.
            word.contains(where: \.isUppercase) ? String(word) : word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    // MARK: - Google Fonts

    /// `@font-face` rules with the font data embedded, or nil when Google has no such family.
    func googleCSS(_ rawFamily: String, weight: Int, italic: Bool) async -> String? {
        // Names with hyphens or digits-only are private aliases ("nyt-cheltenham"), never Google families.
        guard rawFamily.range(of: #"^[A-Za-z][A-Za-z0-9 ]{1,39}$"#, options: .regularExpression) != nil else { return nil }
        let family = Self.titleCase(rawFamily)
        let key = "\(family)-\(weight)-\(italic ? "i" : "n")".replacingOccurrences(of: " ", with: "_")
        let cacheFile = cacheFolder.appendingPathComponent(key + ".css")
        let remembered = recall(key)
        if let remembered { return remembered.isEmpty ? nil : remembered }
        if let saved = try? String(contentsOf: cacheFile, encoding: .utf8), saved.contains("@font-face") {
            remember(key, saved)
            return saved
        }

        let name = family.replacingOccurrences(of: " ", with: "+")
        let specs = italic
            ? ["\(name):ital,wght@1,\(weight)", "\(name):ital@1", "\(name):wght@\(weight)", name]
            : ["\(name):wght@\(weight)", name, "\(name):wght@700", "\(name):wght@400"]
        var sheet: String?
        for spec in specs {
            guard let url = URL(string: "https://fonts.googleapis.com/css2?family=\(spec)&display=block") else { continue }
            if let (data, _) = try? await SafeDownloader.shared.data(from: url, maxBytes: 400_000),
               let text = String(data: data, encoding: .utf8), text.contains("@font-face") {
                sheet = text
                break
            }
        }
        guard let sheet else { remember(key, ""); return nil }

        // Keep the Latin subsets and embed their files.
        let block = try! NSRegularExpression(pattern: #"/\*\s*([\w-]+)\s*\*/\s*@font-face\s*\{([^}]*)\}"#)
        let ns = sheet as NSString
        var css = ""
        for m in block.matches(in: sheet, range: NSRange(location: 0, length: ns.length)) {
            let subset = ns.substring(with: m.range(at: 1))
            guard subset == "latin" || subset == "latin-ext" else { continue }
            let body = ns.substring(with: m.range(at: 2))
            guard let src = Self.capture(#"url\((https://[^)\s]+)\)"#, in: body), let fileURL = URL(string: src),
                  let host = fileURL.host, Self.trustedHosts.contains(host), fileURL.scheme == "https",
                  let (font, _) = try? await SafeDownloader.shared.data(from: fileURL, maxBytes: Self.maxFontBytes),
                  Self.looksLikeFont(font) else { continue }
            let faceWeight = Self.capture(#"font-weight:\s*([0-9 ]+);"#, in: body) ?? String(weight)
            let faceStyle = Self.capture(#"font-style:\s*(\w+);"#, in: body) ?? "normal"
            let range = Self.capture(#"unicode-range:\s*([^;]+);"#, in: body).map { "unicode-range: \($0);" } ?? ""
            let format = src.hasSuffix(".woff2") ? "woff2" : (src.hasSuffix(".woff") ? "woff" : "truetype")
            css += """
                @font-face { font-family: "\(CardRenderer.cssName(family))"; font-style: \(faceStyle); font-weight: \(faceWeight.trimmingCharacters(in: .whitespaces)); \
                src: url(data:font/\(format);base64,\(font.base64EncodedString())) format("\(format)"); \(range) }

                """
        }
        guard !css.isEmpty else { remember(key, ""); return nil }
        try? css.write(to: cacheFile, atomically: true, encoding: .utf8)
        remember(key, css)
        return css
    }

    private func recall(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return memory[key]
    }

    private func remember(_ key: String, _ css: String) {
        lock.lock()
        memory[key] = css
        lock.unlock()
    }

    static func capture(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
        return (text as NSString).substring(with: m.range(at: 1))
    }

    static func looksLikeFont(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(4))
        guard b.count == 4 else { return false }
        return b == [0x77, 0x4F, 0x46, 0x32] || b == [0x77, 0x4F, 0x46, 0x46]       // wOF2, wOFF
            || b == [0x00, 0x01, 0x00, 0x00] || b == [0x4F, 0x54, 0x54, 0x4F]       // TrueType, OpenType
    }
}
