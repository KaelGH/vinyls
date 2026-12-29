import Foundation
import SwiftData

/// An album page in a navigation path, with the row it was opened from. The row travels with the
/// page: kept in a separate state, it sometimes changed after the page was built, which then zoomed
/// out of another row (often off screen).
struct AlbumPage: Hashable {
    let album: Album
    /// Track found by the search whose row was tapped; `nil` from the album's own row.
    var track: FoundTrack.ID?
    /// Collection whose row was tapped.
    var collectionID: String?

    init(_ album: Album, from track: FoundTrack.ID? = nil, in collectionID: String? = nil) {
        self.album = album
        self.track = track
        self.collectionID = collectionID
    }

    /// Identifies the row for the zoom transition.
    var zoomSource: AnyHashable { track.map(AnyHashable.init) ?? Self.rowID(of: album, in: collectionID) }

    /// The same album can have a row in the list and in collections opened above it.
    static func rowID(of album: Album, in collectionID: String?) -> AnyHashable {
        if let collectionID { AnyHashable(CollectionRow(collectionID: collectionID, album: album.persistentModelID)) }
        else { AnyHashable(album.persistentModelID) }
    }

    private struct CollectionRow: Hashable {
        let collectionID: String
        let album: PersistentIdentifier
    }
}
