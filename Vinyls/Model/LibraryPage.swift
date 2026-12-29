import Foundation

/// Pages opened in a tab, whichever it is: a collection lists albums, and an album its collections.
enum LibraryPage: Hashable {
    /// Its `collectionID`: a collection whose deletion is undone is another object.
    case collection(String)
    case album(AlbumPage)

    var album: Album? {
        if case .album(let page) = self { page.album } else { nil }
    }
}

extension [LibraryPage] {
    /// Goes back to the collection when it is already open below, instead of piling it up again.
    mutating func openCollection(_ id: String) {
        if let index = firstIndex(of: .collection(id)) {
            removeSubrange((index + 1)...)
        } else {
            append(.collection(id))
        }
    }

    /// Leaves a deleted collection, along with the pages opened from it.
    mutating func closeCollection(_ id: String) {
        if let index = firstIndex(of: .collection(id)) { removeSubrange(index...) }
    }
}
