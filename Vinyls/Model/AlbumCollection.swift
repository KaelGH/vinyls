import Foundation
import SwiftData

/// Albums the user put together under a name. An album can be in several collections, or none.
///
/// It holds the albums' `releaseID`s rather than a relationship: an album whose deletion is undone is
/// another object, and iCloud asks for optional relationships on both sides.
@Model
final class AlbumCollection {
    var collectionID: String = UUID().uuidString
    var name: String = ""
    var createdAt: Date = Date.now
    /// In the order they were added.
    var releaseIDs: [String] = []
    /// Photo chosen by the user; `nil` composes the cover from the albums' sleeves.
    @Attribute(.externalStorage) var coverData: Data?

    init(collectionID: String, name: String, createdAt: Date, releaseIDs: [String], coverData: Data?) {
        self.collectionID = collectionID
        self.name = name
        self.createdAt = createdAt
        self.releaseIDs = releaseIDs
        self.coverData = coverData
    }

    func albums(in all: [Album]) -> [Album] {
        let byID = Dictionary(all.map { ($0.releaseID, $0) }, uniquingKeysWith: { first, _ in first })
        return releaseIDs.compactMap { byID[$0] }
    }
}

/// Everything stored about a collection (a test checks that no attribute is missing): what the
/// editor changes, and what undoing gives back.
struct CollectionCopy: Equatable {
    var collectionID = UUID().uuidString
    var name = ""
    var createdAt = Date.now
    var releaseIDs: [String] = []
    var coverData: Data?

    init(releaseIDs: [String] = []) {
        self.releaseIDs = releaseIDs
    }

    init(_ collection: AlbumCollection) {
        collectionID = collection.collectionID
        name = collection.name
        createdAt = collection.createdAt
        releaseIDs = collection.releaseIDs
        coverData = collection.coverData
    }

    func apply(to collection: AlbumCollection) {
        collection.name = name
        collection.createdAt = createdAt
        collection.releaseIDs = releaseIDs
        if collection.coverData != coverData { collection.coverData = coverData }
    }

    func makeCollection() -> AlbumCollection {
        AlbumCollection(collectionID: collectionID, name: name, createdAt: createdAt, releaseIDs: releaseIDs, coverData: coverData)
    }
}
