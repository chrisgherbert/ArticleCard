import Foundation

public enum CardTheme: String, Codable, CaseIterable, Sendable {
    case light, dark
}

/// The shape of the whole card. The raw value is the class suffix in card.css ("shape-4x5").
public enum CardShape: String, Codable, CaseIterable, Sendable {
    case wide = "16x9", fourFive = "4x5", threeFour = "3x4", square = "1x1"

    public var label: String { rawValue.replacingOccurrences(of: "x", with: ":") }
}

/// The shape of the article photo. `full` shows the whole photo in its own proportions; the
/// others crop it. The raw value is the class suffix in card.css ("photo-4x5").
public enum PhotoShape: String, Codable, CaseIterable, Sendable {
    case full, fourFive = "4x5", threeFour = "3x4", square = "1x1"

    public var label: String { self == .full ? "Full" : rawValue.replacingOccurrences(of: "x", with: ":") }
}

/// The parts of the card that can be moved, and (for the text ones) restyled.
/// The raw value matches `layer-<id>` in the template.
public enum CardElement: String, Codable, CaseIterable, Sendable {
    case logo, headline, subhead, image, credit, meta

    public static let text: [CardElement] = [.headline, .subhead, .meta, .credit]

    public var label: String {
        switch self {
        case .logo: return "Logo"
        case .headline: return "Headline"
        case .subhead: return "Subhead"
        case .image: return "Photo"
        case .credit: return "Photo credit"
        case .meta: return "Byline and date"
        }
    }

    /// Smallest and largest text size, in template pixels (the card is 1600 wide).
    public var sizeRange: ClosedRange<Double> {
        switch self {
        case .headline: return 24...160
        case .subhead: return 14...72
        case .meta: return 12...56
        default: return 10...40
        }
    }
}

/// Where an element sits across the card. The raw value is the class suffix in card.css
/// ("align-headline-center").
public enum CardAlignment: String, Codable, CaseIterable, Sendable {
    case left, center, right
}

/// How far an element has been dragged from where the template puts it, in template pixels.
public struct CardOffset: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double = 0, y: Double = 0) { self.x = x; self.y = y }
    public var isZero: Bool { abs(x) < 0.5 && abs(y) < 0.5 }
}

public struct CardOptions: Codable, Equatable, Sendable {
    public var showSubhead = true
    public var showImage = false
    public var showCredit = true
    public var theme: CardTheme = .light
    /// Card and photo shapes apply only to a card with an image; a text-only card is 16:9.
    public var cardShape: CardShape = .wide
    public var photoShape: PhotoShape = .full
    /// Alignments picked by hand. Missing means the template's own (see `alignment(of:)`).
    public var alignments: [CardElement: CardAlignment] = [:]

    /// The alignment an element has: the one picked, else the template's. The template puts
    /// everything on the left, except the photo on the 16:9 card, which sits right of the text.
    public func alignment(of element: CardElement) -> CardAlignment {
        alignments[element] ?? (element == .image && cardShape == .wide ? .right : .left)
    }
    /// Elements dragged away from their place in the template.
    public var offsets: [CardElement: CardOffset] = [:]
    /// Text sizes picked by hand, in template pixels. Missing means the template's own size
    /// (for the headline, the size the auto-fit step picks).
    public var sizes: [CardElement: Double] = [:]
    /// Font families picked by hand. Missing means the publication's font.
    public var fonts: [CardElement: String] = [:]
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
