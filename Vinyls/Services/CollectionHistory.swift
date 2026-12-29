import SwiftData
import SwiftUI

/// What the user did to the collection, undoable and redoable the iOS way: shake the iPhone, or
/// swipe with three fingers. Every action is registered in the window's `UndoManager`, which keeps
/// them in order and asks for confirmation by itself.
///
/// SwiftData's own undo isn't used: it crashes when the deletion was already saved, and would count
/// each downloaded cover as an action. Albums are copied before being removed, then created again;
/// actions find them by `releaseID`, as the new one is another object.
@MainActor @Observable
final class CollectionHistory {
    static let shared = CollectionHistory()
    /// Posted when there is something new to undo or redo.
    static let didRegister = Notification.Name("CollectionHistory.didRegister")

    /// Result of an undo or redo, for the screens to show it.
    struct Change: Equatable {
        enum Kind { case shown, removed }
        let kind: Kind
        let releaseID: String
        /// Track liked or no longer liked, when that is the change.
        var trackIndex: Int?
        private let id = UUID()
    }

    private(set) var lastChange: Change?

    /// Same, for a collection of albums.
    struct CollectionChange: Equatable {
        enum Kind { case shown, removed, membership }
        let kind: Kind
        let collectionID: String
        private let id = UUID()
    }

    private(set) var lastCollectionChange: CollectionChange?
    @ObservationIgnored weak var undoManager: UndoManager?

    // MARK: Actions of the user

    /// To call once `album` is in the collection.
    func didAdd(_ album: Album) {
        guard let context = album.modelContext else { return }
        registerRemoval(of: album.releaseID, in: context, named: Self.addName)
    }

    func delete(_ album: Album) {
        guard let context = album.modelContext else { return }
        remove(album, from: context, named: Self.deleteName)
    }

    /// Runs `changes`, which edit how the album looks.
    func edit(_ album: Album, _ changes: () -> Void) {
        let before = AlbumLook(album)
        changes()
        guard let context = album.modelContext, AlbumLook(album) != before else { return }
        try? context.save()
        registerLook(before, of: album.releaseID, in: context)
    }

    /// Stars from 1 to 5, or `nil` to remove them.
    func rate(_ album: Album, _ rating: Int?) {
        guard let context = album.modelContext, album.rating != rating else { return }
        let before = album.rating
        album.rating = rating
        try? context.save()
        let releaseID = album.releaseID
        register(named: Self.ratingName) { history in
            guard let album = Self.album(releaseID, in: context) else { return }
            withAnimation { history.rate(album, before) }
            history.lastChange = Change(kind: .shown, releaseID: releaseID)
        }
    }

    /// Likes the track at `index`, or no longer does.
    func toggleLike(at index: Int, of album: Album) {
        guard let tracks = album.tracks, tracks.indices.contains(index) else { return }
        setLike(at: index, of: album, to: tracks[index].isLiked == true ? nil : true, since: tracks[index].isLiked == true ? nil : .now)
    }

    /// Undoing gives the track its date back, and so its place among the favorites.
    private func setLike(at index: Int, of album: Album, to isLiked: Bool?, since date: Date?) {
        guard let context = album.modelContext, var tracks = album.tracks, tracks.indices.contains(index) else { return }
        let before = tracks[index]
        tracks[index].isLiked = isLiked
        tracks[index].likedAt = date
        album.tracks = tracks
        try? context.save()
        let releaseID = album.releaseID
        register(named: Self.likeName) { history in
            guard let album = Self.album(releaseID, in: context) else { return }
            history.setLike(at: index, of: album, to: before.isLiked, since: before.likedAt)
            history.lastChange = Change(kind: .shown, releaseID: releaseID, trackIndex: index)
        }
    }

    // MARK: Collections

    /// Creates the collection, or changes it when it exists.
    func save(_ copy: CollectionCopy, in context: ModelContext) {
        let exists = Self.collection(copy.collectionID, in: context) != nil
        setCollection(copy.collectionID, to: copy, in: context, named: exists ? Self.editCollectionName : Self.addCollectionName)
    }

    /// Its albums stay.
    func delete(_ collection: AlbumCollection) {
        guard let context = collection.modelContext else { return }
        setCollection(collection.collectionID, to: nil, in: context, named: Self.deleteCollectionName)
    }

    func setMembership(of album: Album, in collection: AlbumCollection, to isMember: Bool) {
        guard let context = collection.modelContext, collection.releaseIDs.contains(album.releaseID) != isMember else { return }
        var copy = CollectionCopy(collection)
        if isMember { copy.releaseIDs.append(album.releaseID) } else { copy.releaseIDs.removeAll { $0 == album.releaseID } }
        setCollection(copy.collectionID, to: copy, in: context, named: Self.membershipName, isMembership: true)
    }

    /// Creates, changes or (`nil`) deletes a collection. Undoing sets it back to what it was.
    private func setCollection(
        _ collectionID: String, to copy: CollectionCopy?, in context: ModelContext, named name: String, isMembership: Bool = false
    ) {
        let current = Self.collection(collectionID, in: context)
        let before = current.map(CollectionCopy.init)
        guard before != copy else { return }
        withAnimation {
            if let copy {
                if let current { copy.apply(to: current) } else { context.insert(copy.makeCollection()) }
            } else if let current {
                context.delete(current)
            }
        }
        try? context.save()
        register(named: name) { history in
            history.setCollection(collectionID, to: before, in: context, named: name, isMembership: isMembership)
            history.lastCollectionChange = CollectionChange(
                kind: before == nil ? .removed : isMembership ? .membership : .shown, collectionID: collectionID
            )
        }
    }

    static func collection(_ collectionID: String, in context: ModelContext) -> AlbumCollection? {
        var descriptor = FetchDescriptor<AlbumCollection>(predicate: #Predicate { $0.collectionID == collectionID })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    // MARK: Undo and redo

    private static var addCollectionName: String {
        String(localized: "undo.addCollection", defaultValue: "New Collection", comment: "Follows “Undo” or “Redo” in the system alert.")
    }
    private static var editCollectionName: String {
        String(localized: "undo.editCollection", defaultValue: "Collection Changes", comment: "Follows “Undo” or “Redo” in the system alert.")
    }
    private static var deleteCollectionName: String {
        String(localized: "undo.deleteCollection", defaultValue: "Delete Collection", comment: "Follows “Undo” or “Redo” in the system alert.")
    }
    private static var membershipName: String {
        String(localized: "undo.membership", defaultValue: "Collection Albums", comment: "Follows “Undo” or “Redo” in the system alert.")
    }

    private static var addName: String {
        String(localized: "undo.add", defaultValue: "Add Album", comment: "Follows “Undo” or “Redo” in the system alert.")
    }
    private static var deleteName: String {
        String(localized: "undo.delete", defaultValue: "Delete Album", comment: "Follows “Undo” or “Redo” in the system alert.")
    }
    private static var editName: String {
        String(localized: "undo.edit", defaultValue: "Album Changes", comment: "Follows “Undo” or “Redo” in the system alert.")
    }

    private static var ratingName: String {
        String(localized: "undo.rating", defaultValue: "Rating", comment: "Follows “Undo” or “Redo” in the system alert.")
    }
    private static var likeName: String {
        String(localized: "undo.like", defaultValue: "Favorite Track", comment: "Follows “Undo” or “Redo” in the system alert.")
    }

    private func register(named name: String, _ action: @escaping @MainActor (CollectionHistory) -> Void) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { history in
            MainActor.assumeIsolated { action(history) }
        }
        undoManager.setActionName(name)
        NotificationCenter.default.post(name: Self.didRegister, object: nil)
    }

    private func registerRemoval(of releaseID: String, in context: ModelContext, named name: String) {
        register(named: name) { history in
            guard let album = Self.album(releaseID, in: context) else { return }
            history.remove(album, from: context, named: name)
            history.lastChange = Change(kind: .removed, releaseID: releaseID)
        }
    }

    private func remove(_ album: Album, from context: ModelContext, named name: String) {
        let copy = AlbumCopy(album)
        // It leaves its collections, and undoing puts it back at the same place.
        var places: [String: Int] = [:]
        for collection in (try? context.fetch(FetchDescriptor<AlbumCollection>())) ?? [] {
            guard let index = collection.releaseIDs.firstIndex(of: copy.releaseID) else { continue }
            places[collection.collectionID] = index
            collection.releaseIDs.remove(at: index)
        }
        withAnimation { context.delete(album) }
        try? context.save()
        register(named: name) { [places] in $0.restore(copy, places: places, in: context, named: name) }
    }

    private func restore(_ copy: AlbumCopy, places: [String: Int], in context: ModelContext, named name: String) {
        if Self.album(copy.releaseID, in: context) == nil {
            let album = copy.makeAlbum()
            withAnimation { context.insert(album) }
            for (collectionID, index) in places {
                guard let collection = Self.collection(collectionID, in: context) else { continue }
                collection.releaseIDs.insert(copy.releaseID, at: min(index, collection.releaseIDs.count))
            }
            try? context.save()
            // Removed while its pictures were loading: they are fetched again.
            if !copy.coverChecked || !copy.mediumPhotosChecked {
                // The cover it has may be the small one of the search results.
                CoverLoading.shared.start(album)
                Task { await AlbumImporter.fetchArtwork(for: album) }
            }
        }
        registerRemoval(of: copy.releaseID, in: context, named: name)
        lastChange = Change(kind: .shown, releaseID: copy.releaseID)
    }

    private func registerLook(_ look: AlbumLook, of releaseID: String, in context: ModelContext) {
        register(named: Self.editName) { history in
            guard let album = Self.album(releaseID, in: context) else { return }
            let current = AlbumLook(album)
            withAnimation { look.apply(to: album) }
            try? context.save()
            history.registerLook(current, of: releaseID, in: context)
            history.lastChange = Change(kind: .shown, releaseID: releaseID)
        }
    }

    static func album(_ releaseID: String, in context: ModelContext) -> Album? {
        var descriptor = FetchDescriptor<Album>(predicate: #Predicate { $0.releaseID == releaseID })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}

/// What the disc editor changes.
nonisolated struct AlbumLook: Equatable {
    let discs: [Disc]
    let labelStyleRaw: String
    let blankLabelColor: RGBColor?
    let customCoverData: Data?
    let customLabelData: Data?

    @MainActor init(_ album: Album) {
        discs = album.discs
        labelStyleRaw = album.labelStyleRaw
        blankLabelColor = album.blankLabelColor
        customCoverData = album.customCoverData
        customLabelData = album.customLabelData
    }

    @MainActor func apply(to album: Album) {
        album.discs = discs
        album.labelStyleRaw = labelStyleRaw
        album.blankLabelColor = blankLabelColor
        if album.customCoverData != customCoverData || album.customLabelData != customLabelData {
            album.customCoverData = customCoverData
            album.customLabelData = customLabelData
            album.artworkVersion += 1
        }
    }
}

/// Everything stored about an album (a test checks that no attribute is missing), images included.
struct AlbumCopy {
    let releaseID: String
    let releaseGroupID: String?
    let matchedReleaseID: String?
    let title: String
    let artist: String
    let artistSortName: String
    let year: Int?
    let barcode: String?
    let format: MediaFormat
    let discs: [Disc]
    let edition: String?
    let coverData: Data?
    let addedAt: Date
    let labelPhotosData: Data?
    let photoLooks: [Disc]?
    let labelStyleRaw: String
    let blankLabelColor: RGBColor?
    let mediumPhotosChecked: Bool
    let coverChecked: Bool
    let tracks: [Track]?
    let customCoverData: Data?
    let customLabelData: Data?
    let artworkVersion: Int
    let rating: Int?

    init(_ album: Album) {
        releaseID = album.releaseID
        releaseGroupID = album.releaseGroupID
        matchedReleaseID = album.matchedReleaseID
        title = album.title
        artist = album.artist
        artistSortName = album.artistSortName
        year = album.year
        barcode = album.barcode
        format = album.format
        discs = album.discs
        edition = album.edition
        coverData = album.coverData
        addedAt = album.addedAt
        labelPhotosData = album.labelPhotosData
        photoLooks = album.photoLooks
        labelStyleRaw = album.labelStyleRaw
        blankLabelColor = album.blankLabelColor
        mediumPhotosChecked = album.mediumPhotosChecked
        coverChecked = album.coverChecked
        tracks = album.tracks
        customCoverData = album.customCoverData
        customLabelData = album.customLabelData
        artworkVersion = album.artworkVersion
        rating = album.rating
    }

    func makeAlbum() -> Album {
        let album = Album(
            releaseID: releaseID, releaseGroupID: releaseGroupID, title: title, artist: artist,
            artistSortName: artistSortName, year: year, barcode: barcode, format: format, discs: discs,
            edition: edition, coverData: coverData, addedAt: addedAt
        )
        album.labelPhotosData = labelPhotosData
        album.matchedReleaseID = matchedReleaseID
        album.photoLooks = photoLooks
        album.labelStyleRaw = labelStyleRaw
        album.blankLabelColor = blankLabelColor
        album.mediumPhotosChecked = mediumPhotosChecked
        album.coverChecked = coverChecked
        album.tracks = tracks
        album.customCoverData = customCoverData
        album.customLabelData = customLabelData
        album.artworkVersion = artworkVersion
        album.rating = rating
        return album
    }
}
