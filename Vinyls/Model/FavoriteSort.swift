import Foundation

/// Orders of the liked tracks, apart from those of the albums.
enum FavoriteSort: String, CaseIterable, Identifiable {
    case title, artist, year, album, recentlyAdded

    var id: Self { self }

    var label: LocalizedStringResource {
        switch self {
        case .title: "Title"
        case .artist: "Artist"
        case .year: "Year"
        case .album: "Album"
        case .recentlyAdded: "Recently Added"
        }
    }

    var systemImage: String {
        switch self {
        case .title: "textformat"
        case .artist: "music.mic"
        case .year: "calendar"
        case .album: "square.stack"
        case .recentlyAdded: "clock"
        }
    }

    /// Letter of the section index, for the alphabetical orders.
    func indexLetter(for found: FoundTrack) -> String? {
        switch self {
        case .title: Album.indexLetter(for: found.track.title)
        case .artist: Album.indexLetter(for: found.album.artistSortName)
        case .album: Album.indexLetter(for: found.album.title)
        case .year, .recentlyAdded: nil
        }
    }

    var usesIndex: Bool { self == .title || self == .artist || self == .album }

    func sorted(_ tracks: [FoundTrack]) -> [FoundTrack] {
        tracks.sorted { first, second in
            let orders: [ComparisonResult] = switch self {
            case .title: [first.track.title.localizedStandardCompare(second.track.title)]
            case .artist: []
            case .year: [Self.compare(first.album.year ?? .max, second.album.year ?? .max)]
            case .album: [first.album.title.localizedStandardCompare(second.album.title)]
            // Last liked first, then the tracks liked before the date was kept.
            case .recentlyAdded: [Self.compare(second.track.likedAt ?? .distantPast, first.track.likedAt ?? .distantPast)]
            }
            // Then by artist and album, in the order of the record.
            if let order = orders.first(where: { $0 != .orderedSame }) { return order == .orderedAscending }
            let artists = first.album.artistSortName.localizedStandardCompare(second.album.artistSortName)
            if artists != .orderedSame { return artists == .orderedAscending }
            return (first.album.year ?? .max, first.album.title, first.id.releaseID, first.id.index)
                < (second.album.year ?? .max, second.album.title, second.id.releaseID, second.id.index)
        }
    }

    private static func compare<Value: Comparable>(_ first: Value, _ second: Value) -> ComparisonResult {
        first == second ? .orderedSame : first < second ? .orderedAscending : .orderedDescending
    }
}
