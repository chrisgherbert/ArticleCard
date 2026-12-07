import Foundation

/// One saved publication in the logo library (`logos/index.json`).
public struct Publication: Codable, Equatable, Identifiable, Sendable {
    public var domain: String
    public var name: String
    /// Logo for the light card (dark artwork). File name inside `logos/`.
    public var file: String?
    /// Logo for the dark card (light artwork). File name inside `logos/`.
    public var fileDark: String?
    public var sourceURL: String?
    public var savedAt: Date
    public var headlineFont: String?
    public var bodyFont: String?
    public var headlineWeight: Int?
    public var bodyWeight: Int?
    public var headlineItalic: Bool?

    public var id: String { domain }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case domain, name, file
        case fileDark = "file_dark"
        case sourceURL = "source_url"
        case savedAt = "saved_at"
        case headlineFont = "headline_font"
        case bodyFont = "body_font"
        case headlineWeight = "headline_weight"
        case bodyWeight = "body_weight"
        case headlineItalic = "headline_italic"
    }

    public init(domain: String, name: String, file: String? = nil, fileDark: String? = nil,
                sourceURL: String? = nil, savedAt: Date = Date()) {
        self.domain = domain
        self.name = name
        self.file = file
        self.fileDark = fileDark
        self.sourceURL = sourceURL
        self.savedAt = savedAt
    }
}

public enum Domain {
    private static let secondLevel: Set<String> = ["co", "com", "org", "net", "gov", "ac", "edu"]

    /// `www.cooking.nytimes.com` -> `nytimes.com`, `www.bbc.co.uk` -> `bbc.co.uk`.
    public static func normalise(_ host: String) -> String {
        var labels = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")).split(separator: ".").map(String.init)
        if labels.first == "www" { labels.removeFirst() }
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let tld = labels[labels.count - 1], sld = labels[labels.count - 2]
        let keep = (tld.count == 2 && secondLevel.contains(sld)) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    public static func normalise(_ url: URL) -> String {
        normalise(url.host ?? "")
    }

    /// Accepts only things that look like a bare domain, so a domain can be used as a file name.
    public static func isValid(_ domain: String) -> Bool {
        domain.range(of: #"^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$"#, options: .regularExpression) != nil
            && domain.count <= 253
    }
}
