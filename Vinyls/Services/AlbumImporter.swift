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
        let releaseID = release.id
        var descriptor = FetchDescriptor<Album>(predicate: #Predicate { $0.releaseID == releaseID })
        descriptor.fetchLimit = 1
        if let existing = try? context.fetch(descriptor).first {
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
        context.insert(album)
        CollectionHistory.shared.didAdd(album)

        // Cover is fetched after insertion so the row appears immediately.
        // The album may be deleted while its pictures load: nothing more is read from it then.
        await fetchCover(for: album)
        guard album.modelContext != nil else { return .added(album) }
        // Real labels + disc colors from the "Medium" photos, then cover palette as last resort.
        let looks = await fetchMediumPhotos(for: album)
        guard album.modelContext != nil else { return .added(album) }
        let palette = await album.coverData.asyncMap(coverPalette) ?? []
        guard album.modelContext != nil else { return .added(album) }
        album.discs = SupportColorParser.discs(
            from: release.disambiguation,
            count: release.discCount,
            coverPalette: palette,
            photoLooks: looks
        )
        try? context.save()
        return .added(album)
    }

    /// Adds a record described by the user (MusicBrainz doesn't know it): it gets a local ID,
    /// and nothing is ever asked of MusicBrainz or the Cover Art Archive for it.
    static func addManualAlbum(
        title: String, artist: String, year: Int?, format: MediaFormat, discCount: Int,
        edition: String, barcode: String?, cover: Data?, label: Data? = nil, into context: ModelContext
    ) async {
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
    }

    /// Front cover from the Cover Art Archive. Offline, the thumbnail seen in the search results
    /// (kept on disk) stands in until the next launch fetches the real one.
    static func fetchCover(for album: Album) async {
        let cover = await MusicBrainzClient.shared.frontCover(
            releaseID: album.releaseID, releaseGroupID: album.releaseGroupID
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
            guard album.coverData == nil else {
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

        guard let images = await MusicBrainzClient.shared.coverArtImages(releaseID: album.releaseID),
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

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async -> T) async -> T? {
        guard let self else { return nil }
        return await transform(self)
    }
}
