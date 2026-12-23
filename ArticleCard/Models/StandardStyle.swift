import Foundation

/// Base values for automatic sizing. Explicit size and color choices take precedence.
public enum StandardStyle: String, CaseIterable, Codable, Sendable {
    case traditional = "Traditional", modern = "Modern", literary = "Literary", bulletin = "Bulletin"

    public struct Design: Sendable {
        public let headline: ResolvedFont
        public let body: ResolvedFont
        public let previewFace: String
        let maxSize: Int
        let photoMax: Int
        let subhead: Int
        let meta: Int
        let credit: Int
        let leading: String
        let tracking: String
        let light: [UInt32]
        let dark: [UInt32]

        public func palette(_ theme: CardTheme) -> [String: UInt32] {
            Dictionary(uniqueKeysWithValues: zip(["card-bg", "text", "text-soft", "text-muted"],
                                                 theme == .light ? light : dark))
        }
    }

    public var design: Design {
        func face(_ family: String, _ weight: Int, italic: Bool = false) -> ResolvedFont {
            ResolvedFont(wanted: "", family: family, weight: weight, italic: italic, match: .system)
        }
        switch self {
        case .traditional:
            return Design(headline: face("Charter", 700), body: face("Helvetica Neue", 400),
                          previewFace: "Charter-Bold", maxSize: 92, photoMax: 66,
                          subhead: 32, meta: 26, credit: 19, leading: "1.10", tracking: "-0.012em",
                          light: [0xfffcf5, 0x211e1a, 0x403b35, 0x69584b],
                          dark: [0x211f1c, 0xfff9ee, 0xe0d8cc, 0xcebb9e])
        case .modern:
            return Design(headline: face("Avenir Next", 700), body: face("Avenir Next", 500),
                          previewFace: "AvenirNext-Bold", maxSize: 84, photoMax: 60,
                          subhead: 31, meta: 25, credit: 18, leading: "1.12", tracking: "-0.032em",
                          light: [0xf3f8fc, 0x102949, 0x314b62, 0x126078],
                          dark: [0x0a2036, 0xf5faff, 0xc8ddeb, 0x77d9e2])
        case .literary:
            return Design(headline: face("Baskerville", 600, italic: true), body: face("Gill Sans", 400),
                          previewFace: "Baskerville-SemiBoldItalic", maxSize: 98, photoMax: 68,
                          subhead: 34, meta: 28, credit: 21, leading: "1.12", tracking: "0em",
                          light: [0xfcf5f1, 0x542238, 0x493d43, 0x805060],
                          dark: [0x301d29, 0xffeee6, 0xead9db, 0xefb9bd])
        case .bulletin:
            return Design(headline: face("Avenir Next Condensed", 900), body: face("Helvetica Neue", 500),
                          previewFace: "AvenirNextCondensed-Heavy", maxSize: 102, photoMax: 74,
                          subhead: 32, meta: 27, credit: 19, leading: "1.04", tracking: "-0.016em",
                          light: [0xffffff, 0x14171c, 0x303741, 0xa42a18],
                          dark: [0x15171a, 0xffffff, 0xdde1e6, 0xff997c])
        }
    }
}
