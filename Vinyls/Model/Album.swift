import Foundation
import SwiftData

/// Physical support of a release.
nonisolated enum MediaFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case vinyl
    case cd

    var id: Self { self }

    var label: LocalizedStringResource {
        switch self {
        case .vinyl: "Vinyl"
        case .cd: "CD"
        }
    }
}

/// A color stored without UIKit/SwiftUI dependency so it can live in SwiftData.
/// Components are sRGB, or Display P3 for colors picked by the user (wide gamut).
nonisolated struct RGBColor: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    /// `nil`/false = sRGB (optional so colors saved before P3 support still decode).
    var isDisplayP3: Bool?

    init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(hex: UInt32) {
        self.init(
            Double((hex >> 16) & 0xFF) / 255,
            Double((hex >> 8) & 0xFF) / 255,
            Double(hex & 0xFF) / 255
        )
    }
}

/// Appearance of one disc of a release (a 2xLP has two discs).
nonisolated struct Disc: Codable, Hashable, Sendable {
    /// Tint of the disc. `nil` means a classic black vinyl / silver CD.
    var color: RGBColor?
    /// Translucent ("clear", "transparent") pressing.
    var isTranslucent = false
    /// Secondary color for splatter / marbled pressings.
    var splatter: RGBColor?

    static let standard = Disc()
}

/// A track of the release, from MusicBrainz.
nonisolated struct Track: Codable, Hashable, Sendable {
    /// Position of the medium (disc) on the release, from 1.
    var disc: Int
    /// Number as printed on the release: "A1", "B2" on vinyl, "1", "2" on CD.
    var number: String
    var title: String
    /// Duration in milliseconds, when known.
    var length: Int?
    /// Liked by the user (optional so tracks saved before the ratings still decode).
    var isLiked: Bool?
    /// When it was liked (`nil` for the tracks liked before this was kept).
    var likedAt: Date?

    var duration: Duration? { length.map { .milliseconds($0) } }
}

/// What is printed on the center label of the vinyls.
nonisolated enum LabelStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Photo of the real label (Cover Art Archive "Medium"), falling back to the cover.
    case real
    /// The album cover, as in the mockups.
    case cover
    /// Plain sticker, in `Album.blankLabelColor` or else tinted with the disc color.
    case blank
    /// Image chosen by the user (`Album.customLabelData`), falling back to the cover.
    case custom

    var id: Self { self }
}

@Model
final class Album {
    /// MusicBrainz release MBID, or a Discogs release / a record added by hand (see the prefixes below).
    @Attribute(.unique) var releaseID: String
    var releaseGroupID: String?
    /// For a Discogs release: the same edition on MusicBrainz, when its barcode points to a single one.
    var matchedReleaseID: String?
    var title: String
    var artist: String
    /// MusicBrainz sort name ("Prodigy, The"), used for ordering and the section index.
    var artistSortName: String
    var year: Int?
    var barcode: String?
    var format: MediaFormat
    var discs: [Disc]
    /// Free text from MusicBrainz ("red splatter vinyl") kept for display / search.
    var edition: String?
    /// Cover downsampled to ~300 px JPEG at import time to keep the store and memory small.
    @Attribute(.externalStorage) var coverData: Data?
    var addedAt: Date
    /// Real label crops, one per disc (property-list encoded `[Data]`), from "Medium" photos.
    @Attribute(.externalStorage) var labelPhotosData: Data?
    /// Disc looks measured on the "Medium" photos (kept apart so manual edits can be restored).
    var photoLooks: [Disc]?
    var labelStyleRaw: String = LabelStyle.real.rawValue
    /// Color of the blank label chosen by the user; `nil` follows the disc color.
    var blankLabelColor: RGBColor?
    /// True once the Cover Art Archive has been checked for "Medium" photos.
    var mediumPhotosChecked: Bool = false
    /// True once the Cover Art Archive answered for the front cover (found or missing): an album
    /// added offline gets its cover at a later launch.
    var coverChecked: Bool = false
    /// Track list, fetched from MusicBrainz the first time the album is opened (`nil` until then).
    var tracks: [Track]?
    /// Cover chosen by the user from their photos, shown instead of the MusicBrainz one.
    @Attribute(.externalStorage) var customCoverData: Data?
    /// Label image chosen by the user from their photos (`LabelStyle.custom`).
    @Attribute(.externalStorage) var customLabelData: Data?
    /// Bumped whenever one of the images above changes, so decoded images can be cached by
    /// album and version without reading the (externally stored) image data on every render.
    var artworkVersion: Int = 0
    /// Stars given by the user, from 1 to 5.
    var rating: Int?

    init(
        releaseID: String,
        releaseGroupID: String? = nil,
        title: String,
        artist: String,
        artistSortName: String? = nil,
        year: Int? = nil,
        barcode: String? = nil,
        format: MediaFormat,
        discs: [Disc],
        edition: String? = nil,
        coverData: Data? = nil,
        addedAt: Date = .now
    ) {
        self.releaseID = releaseID
        self.releaseGroupID = releaseGroupID
        self.title = title
        self.artist = artist
        self.artistSortName = artistSortName ?? artist
        self.year = year
        self.barcode = barcode
        self.format = format
        self.discs = discs.isEmpty ? [.standard] : discs
        self.edition = edition
        self.coverData = coverData
        self.addedAt = addedAt
    }
}

extension Album {
    /// Start of the `releaseID` of records added by hand (not on MusicBrainz).
    static let manualIDPrefix = "local:"

    /// Start of the `releaseID` of records found in the Discogs catalogue.
    nonisolated static let discogsIDPrefix = "discogs:"

    /// Number of the release on Discogs.
    var discogsID: String? {
        releaseID.hasPrefix(Self.discogsIDPrefix) ? String(releaseID.dropFirst(Self.discogsIDPrefix.count)) : nil
    }

    /// The release on MusicBrainz, when it is known there.
    var musicBrainzID: String? {
        isManual ? nil : discogsID == nil ? releaseID : matchedReleaseID
    }

    /// Added by hand: no MusicBrainz page, track list or Cover Art Archive images.
    var isManual: Bool { releaseID.hasPrefix(Self.manualIDPrefix) }

    var labelStyle: LabelStyle {
        get { LabelStyle(rawValue: labelStyleRaw) ?? .real }
        set { labelStyleRaw = newValue.rawValue }
    }

    var labelPhotos: [Data] {
        get {
            guard let labelPhotosData else { return [] }
            return (try? PropertyListDecoder().decode([Data].self, from: labelPhotosData)) ?? []
        }
        set {
            labelPhotosData = newValue.isEmpty ? nil : try? PropertyListEncoder().encode(newValue)
        }
    }

    /// First letter used by the list section index ("#" for digits / symbols).
    static func indexLetter(for text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        guard let first = folded.first(where: { !$0.isWhitespace }), first.isLetter else { return "#" }
        return String(first).uppercased()
    }

    /// Whether the album itself matches, whatever its tracks (see `tracks(matching:)`).
    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return [title, artist, edition ?? "", year.map(String.init) ?? "", barcode ?? ""]
            .contains { $0.rangeOfSearch(query) != nil }
    }

    /// Tracks whose title contains the text, from 2 characters: a single letter is in nearly all of them.
    func tracks(matching query: String) -> [Track] {
        guard query.count >= 2 else { return [] }
        return (tracks ?? []).filter { $0.title.rangeOfSearch(query) != nil }
    }

    /// "2 vinyls, red splatter": what the (decorative) artwork shows, for VoiceOver.
    var discsDescription: String {
        let count = discs.count
        let kind: String = switch format {
        case .vinyl: String(localized: "^[\(count) vinyl](inflect: true)")
        case .cd: String(localized: "^[\(count) CD](inflect: true)")
        }
        guard let edition, !edition.isEmpty else { return kind }
        return "\(kind), \(edition)"
    }
}
