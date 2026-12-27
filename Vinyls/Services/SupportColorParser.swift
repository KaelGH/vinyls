import Foundation

/// Reads the look of a pressing from its MusicBrainz edition text
/// (release disambiguation such as "red & yellow splatter vinyl" or "vinyle transparent bleu").
///
/// The text decides *what kind* of disc it is (black, colored, translucent, splatter) and the
/// colors it names. Colors the text implies but doesn't name ("Splatter", "Colored vinyl")
/// are taken from the cover palette, so every edition gets its own two colors.
nonisolated enum SupportColorParser {
    private static let namedColors: [(words: [String], color: RGBColor?)] = [
        (["black", "noir", "noire"], nil),
        (["white", "blanc", "blanche", "bone"], RGBColor(hex: 0xEDEBE6)),
        (["red", "rouge", "crimson", "blood"], RGBColor(hex: 0xF21E1D)),
        (["orange"], RGBColor(hex: 0xFF8A1E)),
        (["yellow", "jaune"], RGBColor(hex: 0xFFD60A)),
        (["gold", "golden", "doré", "dore"], RGBColor(hex: 0xFFC95E)),
        (["green", "vert", "verte"], RGBColor(hex: 0x30B94A)),
        (["mint"], RGBColor(hex: 0x8FE3C0)),
        (["turquoise", "teal", "cyan", "aqua"], RGBColor(hex: 0x2FB8C7)),
        (["blue", "bleu", "bleue", "navy"], RGBColor(hex: 0x1F4BFF)),
        (["purple", "violet", "violette", "lilac", "lavender"], RGBColor(hex: 0x8E3BEA)),
        (["pink", "rose", "magenta", "fuchsia"], RGBColor(hex: 0xF04BDE)),
        (["brown", "marron", "brun"], RGBColor(hex: 0x8A5A3B)),
        (["grey", "gray", "gris", "grise", "silver", "argent", "smoke", "smoky"], RGBColor(hex: 0x9AA7A4)),
        (["cream", "beige", "crème", "creme"], RGBColor(hex: 0xF3E3C3)),
    ]

    private static let translucentWords: Set<String> = [
        "clear", "transparent", "translucent", "crystal", "cristal", "see-through",
    ]
    private static let splatterWords: Set<String> = [
        "splatter", "splattered", "splash", "marble", "marbled", "swirl", "galaxy", "haze", "eclipse", "smash",
    ]
    private static let coloredWords: Set<String> = [
        "colored", "coloured", "color", "colour", "couleur", "couleurs", "colorée", "coloree", "picture",
    ]

    private static let otherParts: Set<String> = [
        "label", "labels", "sleeve", "sleeves", "cover", "jacket", "sticker", "stickers", "obi", "print", "text",
        "lettering", "number", "numbers", "logo", "logos", "inner", "inners", "tray", "case", "spine", "border",
    ]

    static let clear = RGBColor(hex: 0xC9D3D6)
    static let black = RGBColor(hex: 0x141414)
    static let defaultSplatter = RGBColor(hex: 0xF5F5F5)

    /// What the edition text says about the pressing, before cover colors are applied.
    struct Edition: Equatable {
        /// Colors in reading order; `nil` entries are an explicit "black".
        var colors: [RGBColor?] = []
        var isTranslucent = false
        var isSplatter = false
        var isColored = false

        var isStandard: Bool { colors.isEmpty && !isTranslucent && !isSplatter && !isColored }
    }

    static func edition(from text: String?) -> Edition {
        guard let text, !text.isEmpty else { return Edition() }
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        var edition = Edition()
        for (index, word) in words.enumerated() {
            // "Red Labels", "Orange Sleeve": the color of something else.
            if index + 1 < words.count, otherParts.contains(words[index + 1]) { continue }
            if let entry = namedColors.first(where: { $0.words.contains(word) }) {
                edition.colors.append(entry.color)
            }
            if translucentWords.contains(word) { edition.isTranslucent = true }
            if splatterWords.contains(word) { edition.isSplatter = true }
            if coloredWords.contains(word) { edition.isColored = true }
        }
        return edition
    }

    /// Builds one `Disc` per physical disc. Priority: colors named in the edition text,
    /// then looks measured on the "Medium" photos, then the cover palette.
    /// - Parameters:
    ///   - coverPalette: dominant cover colors, most prominent first (may be empty).
    ///   - photoLooks: per-disc looks read on the disc photos (`nil` = no usable photo).
    static func discs(
        from text: String?,
        count: Int,
        coverPalette: [RGBColor] = [],
        photoLooks: [Disc?] = []
    ) -> [Disc] {
        let count = max(1, count)
        let edition = edition(from: text)

        if edition.colors.isEmpty, let fallback = photoLooks.compactMap({ $0 }).first {
            return (0..<count).map { index in
                var disc = (index < photoLooks.count ? photoLooks[index] : nil) ?? fallback
                disc.isTranslucent = disc.isTranslucent || edition.isTranslucent
                if edition.isSplatter, disc.splatter == nil {
                    disc.splatter = mostDistinct(from: disc.color, in: coverPalette)
                        ?? disc.color.map(companion(of:)) ?? defaultSplatter
                }
                return disc
            }
        }

        guard !edition.isStandard else { return Array(repeating: .standard, count: count) }

        if edition.isSplatter {
            // Two colors: background + splatter. Named colors first, then the cover palette.
            let base: RGBColor? = edition.colors.first ?? coverPalette.first ?? (edition.isTranslucent ? clear : nil)
            let accent: RGBColor = edition.colors.dropFirst().first.flatMap { $0 }
                ?? (base != nil && edition.colors.count > 1 ? black : nil) // "Orange with Black Splatter"
                ?? mostDistinct(from: base, in: coverPalette)
                ?? base.map(companion(of:))
                ?? defaultSplatter
            let disc = Disc(color: base, isTranslucent: edition.isTranslucent, splatter: accent)
            return Array(repeating: disc, count: count)
        }

        // "red, green & gold" on a 3xLP → one color per disc.
        if edition.colors.count >= count, count > 1 {
            return edition.colors.prefix(count).map { Disc(color: $0, isTranslucent: edition.isTranslucent) }
        }

        let color: RGBColor?
        if let first = edition.colors.first {
            color = first
        } else {
            color = (edition.isColored ? coverPalette.first : nil) ?? (edition.isTranslucent ? clear : nil)
        }
        return Array(repeating: Disc(color: color, isTranslucent: edition.isTranslucent), count: count)
    }

    /// Splatter color for a single-hue edition: neighbouring hue (+30°), lighter and brighter
    /// (red → yellow-orange, blue → cyan…). Greys and whites get a white splatter.
    static func companion(of base: RGBColor) -> RGBColor {
        var (h, s, _) = base.hsv
        guard s > 0.2 else { return defaultSplatter }
        h = (h + 30.0 / 360).truncatingRemainder(dividingBy: 1)
        s *= 0.85
        return RGBColor(hue: h, saturation: s, value: 1)
    }

    /// The palette color farthest from `base` (a black base counts as black).
    private static func mostDistinct(from base: RGBColor?, in palette: [RGBColor]) -> RGBColor? {
        let reference = base ?? RGBColor(0, 0, 0)
        return palette
            .filter { $0 != base }
            .max { $0.distance(to: reference) < $1.distance(to: reference) }
            .flatMap { $0.distance(to: reference) > 0.25 ? $0 : nil }
    }
}

extension RGBColor {
    nonisolated func distance(to other: RGBColor) -> Double {
        let dr = red - other.red, dg = green - other.green, db = blue - other.blue
        return (dr * dr + dg * dg + db * db).squareRoot()
    }

    nonisolated var hsv: (hue: Double, saturation: Double, value: Double) {
        let maxC = max(red, green, blue), minC = min(red, green, blue), delta = maxC - minC
        let saturation = maxC == 0 ? 0 : delta / maxC
        guard delta > 0 else { return (0, saturation, maxC) }
        var hue = maxC == red ? (green - blue) / delta : maxC == green ? 2 + (blue - red) / delta : 4 + (red - green) / delta
        hue /= 6
        return (hue < 0 ? hue + 1 : hue, saturation, maxC)
    }

    nonisolated init(hue: Double, saturation: Double, value: Double) {
        let sector = hue * 6, i = Int(sector) % 6, f = sector - floor(sector)
        let p = value * (1 - saturation), q = value * (1 - saturation * f), t = value * (1 - saturation * (1 - f))
        switch i {
        case 0: self.init(value, t, p)
        case 1: self.init(q, value, p)
        case 2: self.init(p, value, t)
        case 3: self.init(p, q, value)
        case 4: self.init(t, p, value)
        default: self.init(value, p, q)
        }
    }
}
