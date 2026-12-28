import Foundation
import SwiftData

/// An album page in a navigation path, with the row it was opened from. The row travels with the
/// page: kept in a separate state, it sometimes changed after the page was built, which then zoomed
/// out of another row (often off screen).
struct AlbumPage: Hashable {
    let album: Album
    /// Track found by the search whose row was tapped; `nil` from the album's own row.
    var track: FoundTrack.ID?

    init(_ album: Album, from track: FoundTrack.ID? = nil) {
        self.album = album
        self.track = track
    }

    /// Identifies the row for the zoom transition.
    var zoomSource: AnyHashable { track.map(AnyHashable.init) ?? AnyHashable(album.persistentModelID) }
}
