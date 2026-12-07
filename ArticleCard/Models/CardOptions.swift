import Foundation

public enum CardTheme: String, Codable, CaseIterable, Sendable {
    case light, dark
}

public struct CardOptions: Codable, Equatable, Sendable {
    public var showSubhead = true
    public var showImage = false
    public var showCredit = true
    public var theme: CardTheme = .light
    public init() {}
}

/// How a font was matched to the publication's own typeface.
public enum FontMatch: String, Codable, Sendable {
    case saved, installed, google, lookAlike, system

    public var isExact: Bool { self == .installed || self == .google || self == .saved }
}

public struct ResolvedFont: Equatable, Sendable {
    /// The family the publication's page asked for.
    public var wanted: String
    /// The family the card will use.
    public var family: String
    public var weight: Int
    public var italic: Bool
    public var match: FontMatch
    /// `@font-face` rules with embedded data, empty for installed fonts.
    public var css: String

    public init(wanted: String, family: String, weight: Int, italic: Bool = false, match: FontMatch, css: String = "") {
        self.wanted = wanted
        self.family = family
        self.weight = weight
        self.italic = italic
        self.match = match
        self.css = css
    }

    public var summary: String {
        switch match {
        case .saved: return "\(family) (saved for this publication)"
        case .installed: return "\(family) (exact match, installed on this Mac)"
        case .google: return "\(family) (exact match, Google Fonts)"
        case .lookAlike: return "\(family) (look-alike for \(wanted))"
        case .system: return "\(family) (default, no font detected)"
        }
    }
}

/// Everything the renderer needs. Text is plain text and is escaped by the renderer.
public struct CardContent: Equatable, Sendable {
    public var headline = ""
    public var subhead = ""
    public var byline = ""
    public var date = ""
    public var credit = ""
    public var publicationName = ""
    /// PNG data, already flattened and size-checked.
    public var logo: Data?
    /// PNG or JPEG data of the article image.
    public var image: Data?
    public var headlineFont = ResolvedFont(wanted: "", family: "Georgia", weight: 700, match: .system)
    public var bodyFont = ResolvedFont(wanted: "", family: "Helvetica Neue", weight: 400, match: .system)
    public init() {}
}
