import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

/// Turns a MusicBrainz release into an `Album` stored in SwiftData.
enum AlbumImporter {
    enum Outcome {
        case added(Album)
        case alreadyOwned(Album)
    }

    /// `format` is the one chosen by the user when MusicBrainz lists neither vinyl nor CD.
    static func importRelease(
        _ release: MBRelease, as format: MediaFormat? = nil, into context: ModelContext
    ) async -> Outcome {
        let albums = (try? context.fetch(FetchDescriptor<Album>())) ?? []
        if let existing = albums.first(where: { OwnedReleases.isSame($0, as: release) }) {
            return .alreadyOwned(existing)
        }

        let format = release.format ?? format ?? .vinyl
        let album = Album(
            releaseID: release.id,
            releaseGroupID: release.releaseGroup?.id,
            title: release.title,
            artist: release.artistName,
            artistSortName: release.artistSortName,
            year: release.year,
            barcode: release.barcode,
            format: format,
            discs: SupportColorParser.discs(from: release.disambiguation, count: release.discCount),
            edition: release.disambiguation
        )
        // The cover seen in the search results stands in until the full one comes.
        let thumbnails = MusicBrainzClient.thumbnailURLs(releaseID: release.id, releaseGroupID: release.releaseGroup?.id)
        if let thumbnail = ThumbnailCache.cachedData(from: thumbnails) {
            album.coverData = await downsample(thumbnail, square: true)
        }
        context.insert(album)
        CollectionHistory.shared.didAdd(album)
        try? context.save()

        // The album opens straight away: its cover and labels, which may take a while when
        // MusicBrainz is busy, appear on its page when they come (it fetches the tracks itself).
        CoverLoading.shared.start(album)
        Task { await fetchArtwork(for: album) }
        return .added(album)
    }

    /// Cover, then real labels + disc colors from the "Medium" photos, then cover palette as last
    /// resort. Discs edited by the user, before or in the meantime, are left alone.
    static func fetchArtwork(for album: Album) async {
        let edition = album.edition, count = album.discs.count
        let original = SupportColorParser.discs(from: edition, count: count)
        // The album may be deleted while its pictures load: nothing more is read from it then.
        await fetchStandInCover(for: album)
        guard album.modelContext != nil else { return }
        await fetchCover(for: album)
        guard album.modelContext != nil else { return }
        let looks = await fetchMediumPhotos(for: album)
        guard album.modelContext != nil else { return }
        let palette = await album.coverData.asyncMap(coverPalette) ?? []
        guard album.modelContext != nil, album.discs == original else { return }
        album.discs = SupportColorParser.discs(from: edition, count: count, coverPalette: palette, photoLooks: looks)
        try? album.modelContext?.save()
    }

    /// A Discogs release: shows the album's small cover (the search usually found the album already)
    /// before looking for the very edition, which takes one or two more requests.
    private static func fetchStandInCover(for album: Album) async {
        guard album.discogsID != nil, album.coverData == nil else { return }
        if album.releaseGroupID == nil {
            let name = AlbumName(artist: album.artist, title: album.title)
            await ReleaseSearch.prefetchedCover(of: name)
            let group = (try? await MusicBrainzClient.shared.releaseGroups(for: [name]))?[name]
            guard album.modelContext != nil else { return }
            album.releaseGroupID = group?.id
        }
        let urls = MusicBrainzClient.thumbnailURLs(releaseID: album.releaseID, releaseGroupID: album.releaseGroupID)
        guard await ThumbnailCache.image(from: urls) != nil, let thumbnail = ThumbnailCache.cachedData(from: urls) else { return }
        let cover = await downsample(thumbnail, square: true)
        guard album.modelContext != nil, album.coverData == nil else { return }
        album.coverData = cover
        album.artworkVersion += 1
    }

    /// Finds a Discogs release on MusicBrainz, for its pictures: the same edition when its barcode
    /// points to a single one, else the album. False when MusicBrainz couldn't be asked.
    private static func matchOnMusicBrainz(_ album: Album) async -> Bool {
        guard album.discogsID != nil, album.matchedReleaseID == nil else { return true }
        let name = AlbumName(artist: album.artist, title: album.title)
        if let barcode = album.barcode {
            guard let found = try? await MusicBrainzClient.shared.releases(barcode: barcode).releases else { return false }
            guard album.modelContext != nil else { return false }
            let editions = found.filter { $0.format == album.format }
            if editions.count == 1 { album.matchedReleaseID = editions[0].id }
            if let group = (editions.first ?? found.first)?.releaseGroup { album.releaseGroupID = group.id }
        }
        guard album.releaseGroupID == nil else { return true }
        guard let groups = try? await MusicBrainzClient.shared.releaseGroups(for: [name]) else { return false }
        guard album.modelContext != nil else { return false }
        album.releaseGroupID = groups[name]?.id
        return true
    }

    /// Adds a record described by the user (MusicBrainz doesn't know it): it gets a local ID,
    /// and nothing is ever asked of MusicBrainz or the Cover Art Archive for it.
    static func addManualAlbum(
        title: String, artist: String, year: Int?, format: MediaFormat, discCount: Int,
        edition: String, barcode: String?, cover: Data?, label: Data? = nil, into context: ModelContext
    ) async -> Album {
        let edition = edition.isEmpty ? nil : edition
        let palette = await cover.asyncMap(coverPalette) ?? []
        let album = Album(
            releaseID: Album.manualIDPrefix + UUID().uuidString,
            title: title,
            artist: artist,
            year: year,
            barcode: barcode,
            format: format,
            discs: SupportColorParser.discs(from: edition, count: discCount, coverPalette: palette),
            edition: edition,
            coverData: cover
        )
        album.coverChecked = true
        album.mediumPhotosChecked = true
        album.tracks = []
        if let label {
            album.customLabelData = label
            album.labelStyle = .custom
        }
        context.insert(album)
        try? context.save()
        CollectionHistory.shared.didAdd(album)
        return album
    }

    /// Front cover from the Cover Art Archive. Offline, the thumbnail seen in the search results
    /// (kept on disk) stands in until the next launch fetches the real one.
    static func fetchCover(for album: Album) async {
        let releaseID = album.releaseID
        CoverLoading.shared.start(album)
        defer { CoverLoading.shared.stop(releaseID) }
        guard await matchOnMusicBrainz(album) else { return }
        let cover = await MusicBrainzClient.shared.frontCover(
            releaseID: album.musicBrainzID, releaseGroupID: album.releaseGroupID
        )
        guard album.modelContext != nil else { return }
        switch cover {
        case .found(let raw):
            let cover = await downsample(raw, square: true)
            guard album.modelContext != nil else { return }
            album.coverData = cover
            album.coverChecked = true
        case .missing:
            album.coverChecked = true
        case .unreachable:
            guard album.coverData == nil else { return }
            let urls = MusicBrainzClient.thumbnailURLs(releaseID: album.releaseID, releaseGroupID: album.releaseGroupID)
            guard let thumbnail = ThumbnailCache.cachedData(from: urls) else { return }
            let cover = await downsample(thumbnail, square: true)
            guard album.modelContext != nil else { return }
            album.coverData = cover
        }
        album.artworkVersion += 1
    }

    /// Albums added offline: fetch their cover (and the disc colors drawn from it) once online.
    static func enrichMissingCovers(in context: ModelContext) async {
        let descriptor = FetchDescriptor<Album>(predicate: #Predicate { !$0.coverChecked })
        guard let albums = try? context.fetch(descriptor) else { return }
        for album in albums {
            guard album.modelContext != nil else { continue } // deleted since
            // Albums that already have their cover (imported before this flag existed) need no request.
            // Discogs releases came later: theirs is the small stand-in, to replace.
            guard album.coverData == nil || album.discogsID != nil else {
                album.coverChecked = true
                continue
            }
            let untouched = album.discs == SupportColorParser.discs(from: album.edition, count: album.discs.count)
            await fetchCover(for: album)
            guard album.modelContext != nil else { continue }
            if untouched, let cover = album.coverData {
                let palette = await coverPalette(cover)
                guard album.modelContext != nil else { continue }
                album.discs = SupportColorParser.discs(
                    from: album.edition, count: album.discs.count,
                    coverPalette: palette, photoLooks: album.photoLooks ?? []
                )
            }
            try? context.save()
        }
        try? context.save()
    }

    /// Downloads the "Medium" photos (vinyl only), stores the label crops and the measured looks.
    /// Returns the per-disc looks (`nil` where no usable photo). The album is only marked as
    /// checked once the archive really answered: offline, it is tried again at the next launch.
    @discardableResult
    static func fetchMediumPhotos(for album: Album) async -> [Disc?] {
        let count = album.discs.count
        guard album.format == .vinyl else {
            album.mediumPhotosChecked = true
            return []
        }

        // A Discogs release: not looked for on MusicBrainz yet, or this very pressing isn't there.
        guard album.discogsID == nil || album.coverChecked else { return [] }
        guard let releaseID = album.musicBrainzID else {
            album.mediumPhotosChecked = true
            return []
        }

        guard let images = await MusicBrainzClient.shared.coverArtImages(releaseID: releaseID),
              album.modelContext != nil
        else { return [] }
        let selected = MediumPhotoSelector.photos(for: count, from: images)
        guard selected.contains(where: { $0 != nil }) else {
            album.mediumPhotosChecked = true
            return []
        }

        // Same photo reused on several discs is downloaded and analyzed once.
        var analyzed: [URL: MediumPhotoAnalyzer.Result] = [:]
        var results: [MediumPhotoAnalyzer.Result?] = []
        var downloadFailed = false
        for image in selected {
            guard let url = image?.url500 else { results.append(nil); continue }
            if analyzed[url] == nil {
                if let data = await MusicBrainzClient.shared.download(url) {
                    analyzed[url] = await analyzeMedium(data)
                } else {
                    downloadFailed = true
                }
            }
            results.append(analyzed[url])
        }

        guard album.modelContext != nil else { return [] }
        let labels = results.compactMap { $0?.label }
        album.labelPhotos = labels.count == count ? labels : (labels.first.map { Array(repeating: $0, count: count) } ?? [])
        album.artworkVersion += 1
        let looks = results.map { $0?.look }
        album.photoLooks = looks.contains(where: { $0 != nil }) ? looks.map { $0 ?? .standard } : nil
        if !downloadFailed { album.mediumPhotosChecked = true }
        return looks
    }

    /// Albums imported before label photos existed: fetch them once, in the background.
    /// Colors are only replaced on albums still showing the plain text-derived look (never on manual edits).
    static func enrichMissingMediumPhotos(in context: ModelContext) async {
        let descriptor = FetchDescriptor<Album>(predicate: #Predicate { !$0.mediumPhotosChecked })
        guard let albums = try? context.fetch(descriptor) else { return }
        for album in albums {
            guard album.modelContext != nil else { continue } // deleted since
            let untouched = album.discs == SupportColorParser.discs(from: album.edition, count: album.discs.count)
            let looks = await fetchMediumPhotos(for: album)
            guard album.modelContext != nil else { continue }
            if untouched, looks.contains(where: { $0 != nil }) {
                let palette = await album.coverData.asyncMap(coverPalette) ?? []
                guard album.modelContext != nil else { continue }
                album.discs = SupportColorParser.discs(
                    from: album.edition, count: album.discs.count, coverPalette: palette, photoLooks: looks
                )
            }
            try? context.save()
        }
    }

    /// Track lists of the albums that were never opened. Offline or with MusicBrainz too busy, the
    /// rest waits for the next launch.
    static func enrichMissingTracks(
        in context: ModelContext, fetch: @MainActor (Album) async throws -> [Track] = ReleaseSearch.tracks
    ) async {
        // Filtered here: a predicate can't look into the encoded tracks.
        let albums = ((try? context.fetch(FetchDescriptor<Album>())) ?? []).filter { $0.tracks == nil && !$0.isManual }
        var failures = 0
        for album in albums {
            // Deleted or opened since.
            guard album.modelContext != nil, album.tracks == nil else { continue }
            do {
                let tracks = try await fetch(album)
                guard album.modelContext != nil else { continue }
                album.tracks = tracks
                try? context.save()
                failures = 0
            } catch CatalogError.unavailable {
                // Only on Discogs: says nothing about the others.
            } catch {
                failures += 1
                if failures == 3 || Task.isCancelled { return }
            }
        }
    }

    @concurrent
    static func analyzeMedium(_ data: Data) async -> MediumPhotoAnalyzer.Result {
        MediumPhotoAnalyzer.analyze(data)
    }

    @concurrent
    static func coverPalette(_ data: Data) async -> [RGBColor] {
        CoverPalette.colors(from: data)
    }

    /// Re-encodes a cover to a small JPEG (300 px ≈ 100 pt @3x) off the main actor.
    @concurrent
    /// `square`: cropped to its centered square (covers and labels are square), `maxPixelSize` wide.
    static func downsample(_ data: Data, maxPixelSize: Int = 300, square: Bool = false) async -> Data? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        var pixelSize = maxPixelSize
        if square,
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int,
           min(width, height) > 0 {
            // The square keeps `maxPixelSize` once the longer side is cropped.
            pixelSize = maxPixelSize * max(width, height) / min(width, height)
        }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ] as CFDictionary
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return nil }
        if square, image.width != image.height {
            let side = min(image.width, image.height)
            let crop = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
            guard let cropped = image.cropping(to: crop) else { return nil }
            image = cropped
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// Which releases are already in the collection. The same record may have been added from
/// MusicBrainz or by hand before the Discogs catalogue: its barcode then tells.
struct OwnedReleases {
    private let ids: Set<String>
    private let barcodes: Set<String>

    init(_ albums: [Album]) {
        ids = Set(albums.map(\.releaseID))
        barcodes = Set(albums.filter { $0.discogsID == nil }.compactMap { Self.key($0.barcode, $0.format) })
    }

    func contains(_ release: MBRelease) -> Bool {
        if ids.contains(release.id) { return true }
        guard release.id.hasPrefix(Album.discogsIDPrefix), let format = release.format,
              let key = Self.key(release.barcode, format) else { return false }
        return barcodes.contains(key)
    }

    static func isSame(_ album: Album, as release: MBRelease) -> Bool { OwnedReleases([album]).contains(release) }

    /// Leading zeros depend on who wrote the barcode down.
    private static func key(_ barcode: String?, _ format: MediaFormat) -> String? {
        let digits = (barcode ?? "").filter(\.isNumber).drop { $0 == "0" }
        return digits.isEmpty ? nil : "\(format.rawValue):\(digits)"
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async -> T) async -> T? {
        guard let self else { return nil }
        return await transform(self)
    }
}
