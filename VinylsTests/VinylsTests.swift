import Foundation
import SwiftData
import SwiftUI
import UIKit
import Testing
@testable import Vinyls

struct SupportColorParserTests {
    @Test func blackOrMissingTextGivesStandardDiscs() {
        #expect(SupportColorParser.discs(from: nil, count: 2) == [.standard, .standard])
        #expect(SupportColorParser.discs(from: "180g black vinyl", count: 1) == [.standard])
    }

    @Test func singleColorAppliesToEveryDisc() {
        let discs = SupportColorParser.discs(from: "Translucent green vinyl", count: 2)
        #expect(discs.count == 2)
        #expect(discs.allSatisfy { $0.color == RGBColor(hex: 0x30B94A) && $0.isTranslucent })
    }

    @Test func splatterUsesSecondColorAsAccent() {
        let disc = SupportColorParser.discs(from: "red & yellow splatter", count: 1)[0]
        #expect(disc.color == RGBColor(hex: 0xF21E1D))
        #expect(disc.splatter == RGBColor(hex: 0xFFD60A))
    }

    @Test func oneColorPerDiscOnMultiDiscReleases() {
        let discs = SupportColorParser.discs(from: "gold, red and green vinyl", count: 3)
        #expect(discs.map(\.color) == [RGBColor(hex: 0xFFC95E), RGBColor(hex: 0xF21E1D), RGBColor(hex: 0x30B94A)])
    }

    @Test func splatterWithoutNamedColorsUsesCoverPalette() {
        let red = RGBColor(0.9, 0.2, 0.1), orange = RGBColor(0.95, 0.5, 0.1), yellow = RGBColor(1, 0.9, 0.2)
        let edition = SupportColorParser.edition(from: "Fire Splatter")
        #expect(edition.isSplatter && edition.colors.isEmpty)

        let disc = SupportColorParser.discs(from: "Fire Splatter", count: 2, coverPalette: [red, orange, yellow])[1]
        #expect(disc.color == red)
        #expect(disc.splatter == yellow) // most distinct from the background
    }

    @Test func singleHueCoverGetsCompanionSplatter() {
        // Measured on the real "Minecraft – Volume Beta" cover: two close oranges only.
        let palette = [RGBColor(0.92, 0.34, 0.02), RGBColor(0.92, 0.49, 0.01)]
        let disc = SupportColorParser.discs(from: "Fire Splatter", count: 2, coverPalette: palette)[0]
        #expect(disc.color == palette[0])
        let splatter = try! #require(disc.splatter)
        #expect(splatter.hsv.value == 1)
        #expect(splatter.green > 0.6 && splatter.blue < 0.3) // warm yellow-orange, not white
    }

    @Test func splatterWithoutAnyColorStillSplatters() {
        let disc = SupportColorParser.discs(from: "Splatter", count: 1)[0]
        #expect(disc.splatter == SupportColorParser.defaultSplatter)
    }

    @Test func oneNamedColorPlusCoverAccent() {
        let blue = RGBColor(0.1, 0.3, 1)
        let disc = SupportColorParser.discs(from: "white splatter", count: 1, coverPalette: [blue])[0]
        #expect(disc.color == RGBColor(hex: 0xEDEBE6))
        #expect(disc.splatter == blue)
    }

    @Test func coloredVinylWithoutNameUsesCover() {
        let pink = RGBColor(0.9, 0.3, 0.8)
        #expect(SupportColorParser.discs(from: "Colored vinyl", count: 1, coverPalette: [pink])[0].color == pink)
    }

    @Test func coverPaletteFindsDominantHues() throws {
        // 2 vertical bands: red and blue.
        let size = 20
        let context = try #require(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 12, height: size))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 12, y: 0, width: 8, height: size))
        let cgImage = try #require(context.makeImage())
        let data = try #require(UIImage(cgImage: cgImage).pngData())

        let palette = CoverPalette.colors(from: data)
        #expect(palette.count >= 2) // two hue families (+ optional highlight)
        #expect(palette[0].red > 0.8 && palette[0].blue < 0.2)
        #expect(palette[1].blue > 0.8 && palette[1].red < 0.2)
    }

    @Test func frenchColorsAreRecognized() {
        #expect(SupportColorParser.discs(from: "vinyle bleu transparent", count: 1)[0].color == RGBColor(hex: 0x1F4BFF))
    }
}

struct ColorConversionTests {
    @Test func pickedColorsAreStoredInDisplayP3() {
        let picked = RGBColor(RGBColor(hex: 0xF21E1D).swiftUIColor)
        #expect(picked.isDisplayP3 == true)
        // Stable once in P3.
        #expect(RGBColor(picked.swiftUIColor).distance(to: picked) < 0.01)
    }

    @Test func wideGamutRedIsNotClippedToSRGB() {
        let p3Red = RGBColor(Color(.displayP3, red: 1, green: 0, blue: 0))
        #expect(p3Red.red > 0.99 && p3Red.green < 0.01 && p3Red.blue < 0.01)
    }
}

struct MusicBrainzDecodingTests {
    @Test func decodesSearchResult() throws {
        let json = """
        {"releases":[{"id":"abc","title":"Discovery","disambiguation":"red vinyl","date":"2021-02-26","country":"XE",
        "barcode":"0190295","artist-credit":[{"name":"Daft Punk","artist":{"id":"a1","name":"Daft Punk","sort-name":"Daft Punk"}}],
        "release-group":{"id":"rg1","primary-type":"Album"},
        "media":[{"format":"12\\" Vinyl","track-count":7},{"format":"12\\" Vinyl","track-count":7}]}]}
        """
        let release = try JSONDecoder().decode(MBSearchResponse.self, from: Data(json.utf8)).releases[0]
        #expect(release.format == .vinyl)
        #expect(release.discCount == 2)
        #expect(release.year == 2021)
        #expect(release.artistName == "Daft Punk")
        #expect(release.releaseGroup?.id == "rg1")
    }

    @Test func indexLetterFoldsDiacriticsAndDigits() {
        #expect(Album.indexLetter(for: "Irène Drésel") == "I")
        #expect(Album.indexLetter(for: "éric") == "E")
        #expect(Album.indexLetter(for: "4x4=12") == "#")
    }
}

// MARK: - Medium photos

/// Draws a fake centered vinyl scan: white background, disc, label, optional blobs.
private func discScan(disc: CGColor, label: CGColor = CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1),
                      blobs: CGColor? = nil) -> Data {
    let size = 400
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    context.setFillColor(disc)
    context.fillEllipse(in: CGRect(x: 4, y: 4, width: size - 8, height: size - 8))
    if let blobs {
        context.setFillColor(blobs)
        for angle in stride(from: 0.0, to: 2 * .pi, by: .pi / 6) {
            let r = 140.0
            context.fillEllipse(in: CGRect(x: 200 + cos(angle) * r - 22, y: 200 + sin(angle) * r - 22, width: 44, height: 44))
        }
    }
    context.setFillColor(label)
    context.fillEllipse(in: CGRect(x: 135, y: 135, width: 130, height: 130))
    return UIImage(cgImage: context.makeImage()!).pngData()!
}

struct MediumPhotoAnalyzerTests {
    @Test func blackVinylIsStandard() {
        let result = MediumPhotoAnalyzer.analyze(discScan(disc: CGColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1)))
        #expect(result.look == .standard)
        #expect(result.label != nil)
    }

    @Test func blueVinylIsColoredBlue() throws {
        let result = MediumPhotoAnalyzer.analyze(discScan(disc: CGColor(srgbRed: 0.1, green: 0.15, blue: 0.8, alpha: 1)))
        let color = try #require(result.look?.color)
        #expect(color.blue > 0.8 && color.red < 0.3)
        #expect(result.look?.splatter == nil)
    }

    @Test func blobsOnBlackAreSplatter() throws {
        let result = MediumPhotoAnalyzer.analyze(discScan(
            disc: CGColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1),
            blobs: CGColor(srgbRed: 0.95, green: 0.2, blue: 0.1, alpha: 1)
        ))
        #expect(result.look?.color == nil)
        let splatter = try #require(result.look?.splatter)
        #expect(splatter.red > 0.8 && splatter.blue < 0.3)
    }

    @Test func labelIsTheCenterCircle() throws {
        let data = try #require(MediumPhotoAnalyzer.analyze(discScan(disc: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))).label)
        let image = try #require(UIImage(data: data)?.cgImage)
        #expect(image.width <= 160 && image.width == image.height)
    }

    @Test func nonSquarePhotosAreIgnored() {
        let context = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = UIImage(cgImage: context.makeImage()!).pngData()!
        #expect(MediumPhotoAnalyzer.analyze(data) == MediumPhotoAnalyzer.Result())
    }
}

struct MediumPhotoSelectorTests {
    private func medium(_ comment: String?) -> CAAImage {
        CAAImage(types: ["Medium"], comment: comment, image: "https://x/\(comment ?? "none")", thumbnails: [:])
    }

    @Test func sideLettersMapToDiscs() {
        #expect(MediumPhotoSelector.sideOffset("side A") == 0)
        #expect(MediumPhotoSelector.sideOffset("Disc 2, Side C") == 2)
        #expect(MediumPhotoSelector.sideOffset("B-side") == 1)
        #expect(MediumPhotoSelector.sideOffset("label") == nil)
    }

    @Test func firstSideOfEachDiscIsPicked() {
        let images = [medium("side B"), medium("side A"), medium("side D"), medium("side C"),
                      CAAImage(types: ["Front"], comment: nil, image: "https://x/front", thumbnails: [:])]
        let picked = MediumPhotoSelector.photos(for: 2, from: images).map { $0?.comment }
        #expect(picked == ["side A", "side C"])
    }

    @Test func singlePhotoIsReusedOnEveryDisc() {
        let picked = MediumPhotoSelector.photos(for: 3, from: [medium("side A")]).map { $0?.comment }
        #expect(picked == ["side A", "side A", "side A"])
    }
}

struct EditionPriorityTests {
    @Test func namedColorsBeatPhotos() {
        let discs = SupportColorParser.discs(from: "red vinyl", count: 1, photoLooks: [Disc(color: RGBColor(0, 0, 1))])
        #expect(discs[0].color == RGBColor(hex: 0xF21E1D))
    }

    @Test func photosBeatSilentEdition() {
        let blue = RGBColor(0.1, 0.2, 0.9)
        let discs = SupportColorParser.discs(from: nil, count: 2, photoLooks: [Disc(color: blue), nil])
        #expect(discs.map(\.color) == [blue, blue])
    }

    @Test func translucentTextAppliesToPhotoLook() {
        let discs = SupportColorParser.discs(from: "clear", count: 1, photoLooks: [Disc(color: RGBColor(0.1, 0.2, 0.9))])
        #expect(discs[0].isTranslucent)
    }
}

struct SearchScopeTests {
    @Test func vinylAndCDExcludeEachOther() {
        #expect(SearchToken.suggestions(after: [.vinyl]) == [.collection, .artist])
        #expect(SearchToken.suggestions(after: []) == SearchToken.allCases)
    }

    @Test func collectionTokenSkipsMusicBrainz() {
        #expect(SearchScope(text: "daft", tokens: [.collection]).includesMusicBrainz == false)
        #expect(SearchScope(text: "daft", tokens: [.vinyl]).includesMusicBrainz)
    }

    @Test func completionPrefersArtistStartingWithText() {
        let albums = [(artist: "Daft Punk", title: "Random Access Memories"),
                      (artist: "Daft Punk", title: "Daft Club"),
                      (artist: "C418", title: "Minecraft")]
        let best = CollectionCompletion.best(for: "daft", in: albums)
        #expect(best == CollectionCompletion(kind: .artist, text: "Daft Punk", count: 2))
        #expect(CollectionCompletion.best(for: "mine", in: albums)?.text == "Minecraft")
        #expect(CollectionCompletion.best(for: "zzz", in: albums) == nil)
    }

    @Test func artistAndFormatShapeTheQuery() {
        let query = MusicBrainzClient.luceneQuery("daft punk", format: .cd, artistOnly: true)
        #expect(query == "artist:((daft OR daft~) (punk OR punk~)) AND \(MusicBrainzClient.cdFormats)")
    }

    @Test func luceneOperatorsAreEscaped() {
        #expect(MusicBrainzClient.luceneQuery("AC/DC", anyFormat: true) == #"((ac\/dc OR acdc~))"#)
        #expect(MusicBrainzClient.luceneQuery("ok? (live)", anyFormat: true) == #"(ok\? (\(live\) OR live~))"#)
    }

    @Test func catalogNumbersAreSearchedToo() {
        #expect(MusicBrainzClient.luceneQuery("V 2940", anyFormat: true) == #"((v 2940) OR catno:"v 2940" OR catno:v2940)"#)
        #expect(MusicBrainzClient.looksLikeCatalogNumber(["cdv2867"]))
        #expect(MusicBrainzClient.looksLikeCatalogNumber(["88985-31234"]))
        #expect(!MusicBrainzClient.looksLikeCatalogNumber(["1989"]))
        #expect(!MusicBrainzClient.looksLikeCatalogNumber(["volume", "2"]))
        #expect(!MusicBrainzClient.looksLikeCatalogNumber(["daft", "punk"]))
    }

    @Test func longWordsAlsoMatchCloseSpellings() {
        #expect(MusicBrainzClient.luceneQuery("Discovry by", anyFormat: true) == "((discovry OR discovry~) by)")
        #expect(MusicBrainzClient.luceneQuery("1989", anyFormat: true) == "(1989)")
    }

    @Test func relaxedResultsKeepEditionsWithoutFormat() throws {
        let json = #"{"count": 3, "releases": [{"id": "v", "title": "A", "media": [{"format": "12\" Vinyl"}]}, {"id": "c", "title": "A", "media": [{"format": "CD"}]}, {"id": "n", "title": "A"}]}"#
        let releases = try JSONDecoder().decode(MBSearchResponse.self, from: Data(json.utf8)).releases
        let strict = ReleaseResults(releases: [], match: .exact, luceneQuery: "", format: .vinyl, strictFormat: true, total: 3, fetched: 3)
        let relaxed = ReleaseResults(releases: [], match: .anyFormat, luceneQuery: "", format: .vinyl, strictFormat: false, total: 3, fetched: 3)
        #expect(strict.filtered(releases).map(\.id) == ["v"])
        #expect(relaxed.filtered(releases).map(\.id) == ["v", "n"])
    }
}

@Suite struct TrackListTests {
    @Test func decodesTracksOfEveryMedium() throws {
        let json = """
        {"media": [
          {"position": 1, "tracks": [{"number": "A1", "position": 1, "title": "Ki", "length": 87000},
                                     {"number": "A2", "position": 2, "title": "Alpha", "length": null}]},
          {"position": 2, "tracks": [{"position": 1, "title": "Biome Fest", "length": 369000}]}
        ]}
        """
        let tracks = try JSONDecoder().decode(MBReleaseTracks.self, from: Data(json.utf8)).tracks
        #expect(tracks.map(\.number) == ["A1", "A2", "1"])
        #expect(tracks.map(\.disc) == [1, 1, 2])
        #expect(tracks[0].duration == .seconds(87))
        #expect(tracks[1].duration == nil)
    }
}

@Suite struct MusicBrainzTrafficTests {
    @Test func typedNumbersAreBarcodesOnlyWhenComplete() {
        #expect(ReleaseLookup(input: "1989") == .text("1989"))
        #expect(ReleaseLookup(input: "724386833051") == .barcode("724386833051")) // UPC-A, valid check digit
        #expect(ReleaseLookup(input: "5099902894225") == .barcode("5099902894225")) // EAN-13
        #expect(ReleaseLookup(input: "96385074") == .barcode("96385074")) // EAN-8, valid check digit
        #expect(ReleaseLookup(input: "72438683") == .text("72438683")) // start of a UPC: wrong check digit
        #expect(ReleaseLookup.isPartialBarcode("7243868"))
        #expect(!ReleaseLookup.isPartialBarcode("1989"))
        #expect(!ReleaseLookup.isPartialBarcode("724386833051"))
    }

    @Test func upcECodesExpandToUPCA() {
        // UPC-E 04252614 is UPC-A 042100005264.
        #expect(ReleaseLookup.upcA(fromUPCE: "04252614") == "042100005264")
        #expect(ReleaseLookup.upcA(fromUPCE: "04252615") == nil) // wrong check digit
        #expect(ReleaseLookup.upcA(fromUPCE: "96385074") == nil) // EAN-8, not UPC-E
        #expect(ReleaseLookup(input: "04252614") == .barcode("04252614"))
    }

    @Test func partialBarcodesAndShortQueriesSkipMusicBrainz() {
        #expect(!SearchScope(text: "7243868").includesMusicBrainz)
        #expect(!SearchScope(text: "da").includesMusicBrainz)
        #expect(SearchScope(text: "daf").includesMusicBrainz)
        #expect(SearchScope(text: "1989").includesMusicBrainz)
    }

    @Test func spacingAndCaseDontChangeTheOnlineSearch() {
        #expect(SearchScope(text: "Daft  Punk ").onlineKey == SearchScope(text: "daft punk").onlineKey)
        #expect(SearchScope(text: "daft punk", tokens: [.vinyl]).onlineKey != SearchScope(text: "daft punk").onlineKey)
        #expect(MusicBrainzClient.luceneQuery(" Daft   Punk") == MusicBrainzClient.luceneQuery("daft punk"))
    }

    @Test func concurrentRequestsAreSpacedOneSecondApart() {
        let start = ContinuousClock.now
        var schedule = RequestSchedule(interval: .seconds(1), start: start)
        // Three callers arriving at the same time each get their own slot.
        let slots = (0..<3).map { _ in schedule.reserve(now: start) }
        #expect(slots == [start, start + .seconds(1), start + .seconds(2)])
        // A cancelled last request gives its slot back; a later one arriving late isn't delayed.
        schedule.release(slots[2])
        #expect(schedule.reserve(now: start) == start + .seconds(2))
        #expect(schedule.reserve(now: start + .seconds(10)) == start + .seconds(10))
    }

    @Test func busyServerPausesEveryRequest() {
        let start = ContinuousClock.now
        var schedule = RequestSchedule(interval: .seconds(1), start: start)
        schedule.pause(until: start + .seconds(5))
        #expect(schedule.reserve(now: start) == start + .seconds(5))
    }

    @Test func searchResultsAreCachedForAWhile() throws {
        let json = #"{"releases": [{"id": "r1", "title": "Discovery"}]}"#
        let releases = ReleasePage(releases: try JSONDecoder().decode(MBSearchResponse.self, from: Data(json.utf8)).releases, total: 1)
        let start = ContinuousClock.now
        var cache = SearchCache(lifetime: .seconds(60), capacity: 2)
        cache.store(releases, for: "a", now: start)
        #expect(cache.page(for: "a", now: start + .seconds(30))?.releases.first?.id == "r1")
        #expect(cache.page(for: "a", now: start + .seconds(61)) == nil)
        // Over capacity, the oldest entry goes.
        cache.store(releases, for: "b", now: start + .seconds(1))
        cache.store(releases, for: "c", now: start + .seconds(2))
        #expect(cache.page(for: "a", now: start + .seconds(3)) == nil)
        #expect(cache.page(for: "c", now: start + .seconds(3)) != nil)
    }
}

struct FrameCropperTests {
    /// A `width` × `height` RGB image on `background`, with `draw` run in top-left-origin coordinates.
    private func image(width: Int = 1200, height: Int = 1600, background: CGColor, draw: (CGContext) -> Void) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        return context.makeImage()!
    }

    private let guide = CGRect(x: 320, y: 520, width: 560, height: 560)

    @Test func guideMapsToAspectFilledImage() {
        // 3:4 photo aspect-filled in a 390 × 844 view: scaled by 844/1600, sides cut.
        let rect = FrameCropper.imageRect(
            for: CGRect(x: 95, y: 322, width: 200, height: 200),
            viewSize: CGSize(width: 390, height: 844),
            imageSize: CGSize(width: 1200, height: 1600)
        )
        let scale = 844.0 / 1600
        #expect(abs(rect.width - 200 / scale) < 0.01)
        #expect(abs(rect.midX - 600) < 0.5)
        #expect(abs(rect.midY - 422 / scale) < 0.5)
    }

    @Test func squareIsKeptInsideTheImage() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let square = FrameCropper.squareInside(CGRect(x: 700, y: -50, width: 400, height: 420), bounds: bounds)
        #expect(square == CGRect(x: 600, y: 0, width: 400, height: 400))
    }

    @Test func offsetAndTiltedCoverIsFound() throws {
        // A cover 60 px right / 40 px up of the guide, slightly rotated, on a light table.
        let photo = image(background: CGColor(gray: 0.8, alpha: 1)) { context in
            context.saveGState()
            context.translateBy(x: 660, y: 760)
            context.rotate(by: 0.05)
            context.setFillColor(CGColor(red: 0.1, green: 0.15, blue: 0.5, alpha: 1))
            context.fill(CGRect(x: -250, y: -250, width: 500, height: 500))
            context.restoreGState()
        }
        let quad = try #require(FrameCropper.detectCover(in: photo, guide: guide))
        #expect(abs(quad.center.x - 660) < 8)
        #expect(abs(quad.center.y - 760) < 8)
        #expect(abs(quad.area - 250_000) < 25_000)
        #expect(FrameCropper.perspectiveCorrected(photo, quad: quad)?.width == FrameCropper.outputSize)
    }

    @Test func offCenterLabelIsFound() throws {
        // A red label (with a lighter print ring) on a black disc, off the guide's center.
        let photo = image(background: CGColor(gray: 0.05, alpha: 1)) { context in
            context.setFillColor(CGColor(red: 0.85, green: 0.1, blue: 0.1, alpha: 1))
            context.fillEllipse(in: CGRect(x: 640 - 240, y: 770 - 240, width: 480, height: 480))
            context.setStrokeColor(CGColor(red: 1, green: 0.8, blue: 0.8, alpha: 1))
            context.setLineWidth(6)
            context.strokeEllipse(in: CGRect(x: 640 - 150, y: 770 - 150, width: 300, height: 300))
        }
        let circle = try #require(FrameCropper.detectLabel(in: photo, guide: guide))
        #expect(abs(circle.center.x - 640) < 6)
        #expect(abs(circle.center.y - 770) < 6)
        #expect(abs(circle.radius - 240) < 8)
    }

    @Test func nothingToSnapToFallsBack() {
        let photo = image(background: CGColor(gray: 0.5, alpha: 1)) { _ in }
        #expect(FrameCropper.detectCover(in: photo, guide: guide) == nil)
        #expect(FrameCropper.detectLabel(in: photo, guide: guide) == nil)
    }
}

struct ReleaseCatalogTests {
    private func releases(_ json: String) throws -> [MBRelease] {
        try JSONDecoder().decode(MBSearchResponse.self, from: Data(json.utf8)).releases
    }

    private let halsey = """
    {"count": 1, "releases": [{"id": "discogs:20128378", "title": "If I Can't Have Love, I Want Power",
     "disambiguation": "Grey Transparent", "date": "2021", "country": "US", "barcode": "602438241934",
     "artist-credit": [{"name": "Halsey", "artist": {"id": "", "name": "Halsey", "sort-name": "Halsey"}}],
     "media": [{"format": "12\\" Vinyl"}], "catalog-number": "B003395101"}]}
    """

    @Test func catalogIsReachedInHTTPS() {
        #expect(CatalogClient.url(host: "") == nil)
        #expect(CatalogClient.url(host: "catalog.example.com")?.absoluteString == "https://catalog.example.com/api/v0r1")
        #expect(CatalogClient.url(host: "192.168.1.2:8765")?.scheme == "https")
        #expect(CatalogClient.url(host: "evil.com/.local")?.scheme == "https")
        #expect(CatalogClient.url(host: "mac.local:8765")?.absoluteString == "http://mac.local:8765/api/v0r1")
    }

    @Test func aSlowSearchDoesNotStopTheCatalog() {
        #expect(!CatalogClient.isUnavailable(504))
        #expect([401, 403, 429, 500, 503].allSatisfy(CatalogClient.isUnavailable))
        #expect(!CatalogClient.isUnavailable(200))
    }

    @Test func readsCatalogRelease() throws {
        let release = try releases(halsey)[0]
        #expect(release.artistName == "Halsey")
        #expect(release.format == .vinyl)
        #expect(release.year == 2021)
        #expect(release.formatSummary.contains("B003395101"))
    }

    @Test func thumbnailsOfCatalogReleasesOnlyUseTheAlbum() {
        #expect(MusicBrainzClient.thumbnailURLs(releaseID: "discogs:1", releaseGroupID: nil).isEmpty)
        #expect(MusicBrainzClient.thumbnailURLs(releaseID: "discogs:1", releaseGroupID: "g").allSatisfy { $0.absoluteString.contains("release-group/g") })
    }

    @Test func identifiersOfEachDatabase() {
        let discogs = Album(releaseID: "discogs:42", title: "T", artist: "A", format: .vinyl, discs: [.standard])
        #expect(discogs.discogsID == "42")
        #expect(discogs.musicBrainzID == nil)
        discogs.matchedReleaseID = "mbid"
        #expect(discogs.musicBrainzID == "mbid")
        let musicBrainz = Album(releaseID: "mbid", title: "T", artist: "A", format: .vinyl, discs: [.standard])
        #expect(musicBrainz.discogsID == nil)
        #expect(musicBrainz.musicBrainzID == "mbid")
    }

    @Test func recognizesRecordsAddedBeforeTheCatalog() throws {
        let release = try releases(halsey)[0]
        func album(_ id: String, _ barcode: String?, _ format: MediaFormat = .vinyl) -> Album {
            Album(releaseID: id, title: "T", artist: "A", barcode: barcode, format: format, discs: [.standard])
        }
        #expect(OwnedReleases([album("mbid", "0602438241934")]).contains(release))
        #expect(!OwnedReleases([album("mbid", "0602438241934", .cd)]).contains(release))
        #expect(!OwnedReleases([album("mbid", nil)]).contains(release))
        // Another pressing with the same barcode is another record.
        #expect(!OwnedReleases([album("discogs:1", "602438241934")]).contains(release))
        #expect(OwnedReleases([album("discogs:20128378", nil)]).contains(release))
    }

    @Test func albumNamesIgnoreCaseAccentsAndPunctuation() {
        #expect(AlbumName(artist: "Beyoncé", title: "Lemonade") == AlbumName(artist: "BEYONCE", title: "Lemonade!"))
        #expect(AlbumName(artist: "C418", title: "Beta").matches(AlbumName(artist: "C418 feat. Someone", title: "Beta")))
        #expect(!AlbumName(artist: "C418", title: "Beta").matches(AlbumName(artist: "C418", title: "Alpha")))
        #expect(!AlbumName(artist: "?", title: "Beta").matches(AlbumName(artist: "C418", title: "Beta")))
    }

    @Test func prefersTheAlbumToTheSingle() throws {
        let json = """
        {"release-groups": [
         {"id": "s", "title": "Weedkiller", "primary-type": "Single", "artist-credit": [{"name": "Ashnikko", "artist": {"id": "1", "name": "Ashnikko", "sort-name": "Ashnikko"}}]},
         {"id": "a", "title": "WEEDKILLER", "primary-type": "Album", "artist-credit": [{"name": "Ashnikko", "artist": {"id": "1", "name": "Ashnikko", "sort-name": "Ashnikko"}}]}]}
        """
        let search = try JSONDecoder().decode(MBReleaseGroupSearch.self, from: Data(json.utf8))
        #expect(search.group(for: AlbumName(artist: "Ashnikko", title: "Weedkiller"))?.id == "a")
        #expect(search.group(for: AlbumName(artist: "Ashnikko", title: "Demidevil")) == nil)
    }

    @Test func colorsOfOtherPartsDontColorTheDisc() {
        #expect(SupportColorParser.discs(from: "Orange Sleeve, Gatefold", count: 1) == [.standard])
        #expect(SupportColorParser.discs(from: "Red Labels", count: 1) == [.standard])
        #expect(SupportColorParser.discs(from: "Silver [Opaque]", count: 1)[0].color == RGBColor(hex: 0x9AA7A4))
        let disc = SupportColorParser.discs(from: "Orange Translucent w/ Black Splatter", count: 1)[0]
        #expect(disc.color == RGBColor(hex: 0xFF8A1E))
        #expect(disc.splatter == SupportColorParser.black)
        #expect(disc.isTranslucent)
    }
}

/// The list may still draw the row of an album just deleted: reading its pictures, which SwiftData
/// can no longer load, used to crash the app.
@MainActor @Suite struct DeletedAlbumTests {
    private func deletedAlbum(in container: ModelContainer) throws -> Album {
        let context = container.mainContext
        let album = Album(releaseID: UUID().uuidString, title: "Title", artist: "Artist", format: .vinyl, discs: [.standard])
        context.insert(album)
        try context.save()
        // Saved after the album, like a downloaded cover, and big enough to be stored in its own file.
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).pngData { context in
            for index in 0..<900 {
                UIColor(hue: .random(in: 0...1), saturation: 1, brightness: 1, alpha: 1).setFill()
                context.fill(CGRect(x: index % 30 * 10, y: index / 30 * 10, width: 10, height: 10))
            }
        }
        album.coverData = picture
        album.labelPhotos = [picture]
        try context.save()
        context.delete(album)
        try context.save()
        return album
    }

    private func container() throws -> ModelContainer {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        return try ModelContainer(for: Album.self, AlbumCollection.self, configurations: ModelConfiguration(url: url))
    }

    @Test func coverOfADeletedAlbumIsEmpty() throws {
        let container = try container()
        #expect(CoverCache.image(for: try deletedAlbum(in: container)) == nil)
    }

    @Test func labelsOfADeletedAlbumAreEmpty() throws {
        let container = try container()
        #expect(CoverCache.labels(for: try deletedAlbum(in: container)).isEmpty)
    }
}

@MainActor @Suite struct CollectionHistoryTests {
    private let container: ModelContainer
    private let history = CollectionHistory()
    private let undoManager = UndoManager()
    private var context: ModelContext { container.mainContext }

    init() throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        container = try ModelContainer(for: Album.self, AlbumCollection.self, configurations: ModelConfiguration(url: url))
        undoManager.groupsByEvent = false
        history.undoManager = undoManager
    }

    /// In the app, each event is a group.
    private func act(_ action: () -> Void) {
        undoManager.beginUndoGrouping()
        action()
        undoManager.endUndoGrouping()
    }

    @discardableResult
    private func addAlbum(_ id: String = "a") throws -> Album {
        let album = Album(releaseID: id, title: "Title", artist: "Artist", format: .vinyl, discs: [.standard])
        album.coverChecked = true
        album.mediumPhotosChecked = true
        context.insert(album)
        try context.save()
        act { history.didAdd(album) }
        return album
    }

    private func album(_ id: String = "a") -> Album? { CollectionHistory.album(id, in: context) }

    /// A new attribute must be copied too, or undoing a deletion would lose it.
    @Test func copiesEveryAttribute() throws {
        let copied = Set(Mirror(reflecting: AlbumCopy(try addAlbum())).children.compactMap(\.label))
        let stored = Set(Schema([Album.self]).entities[0].attributes.map(\.name))
        #expect(copied == stored)
    }

    @Test func undoesAndRedoesASavedDeletion() throws {
        let album = try addAlbum()
        album.coverData = Data(repeating: 1, count: 300_000)
        album.customLabelData = Data(repeating: 2, count: 300_000)
        album.tracks = [Track(disc: 1, number: "A1", title: "One")]
        album.year = 1999
        try context.save()
        let addedAt = album.addedAt
        act { history.delete(album) }
        #expect(self.album() == nil)
        undoManager.undo()
        let restored = try #require(self.album())
        #expect(restored.coverData?.count == 300_000)
        #expect(restored.customLabelData?.first == 2)
        #expect(restored.tracks?.first?.title == "One")
        #expect(restored.year == 1999)
        #expect(restored.addedAt == addedAt)
        #expect(history.lastChange?.kind == .shown)
        undoManager.redo()
        #expect(self.album() == nil)
        #expect(history.lastChange?.kind == .removed)
        undoManager.undo()
        #expect(self.album() != nil)
    }

    /// A cover downloaded after the addition isn't an action: one undo removes the album.
    @Test func undoesAnAdditionAtOnce() throws {
        let album = try addAlbum()
        album.coverData = Data([1])
        album.artworkVersion += 1
        try context.save()
        undoManager.undo()
        #expect(self.album() == nil)
        #expect(!undoManager.canUndo)
        undoManager.redo()
        #expect(self.album()?.coverData == Data([1]))
    }

    @Test func undoesActionsOneByOneAcrossADeletion() throws {
        let album = try addAlbum()
        let version = album.artworkVersion
        act { history.edit(album) {
            album.discs = [.standard, .standard]
            album.customCoverData = Data([3])
            album.artworkVersion += 1
        } }
        act { history.delete(album) }
        undoManager.undo()
        #expect(self.album()?.discs.count == 2)
        // The edit was made on the object since deleted: it applies to the one that replaced it.
        undoManager.undo()
        #expect(self.album()?.discs.count == 1)
        #expect(self.album()?.customCoverData == nil)
        #expect(try #require(self.album()).artworkVersion > version + 1) // images cached by version
        undoManager.redo()
        #expect(self.album()?.customCoverData == Data([3]))
        undoManager.undo()
        undoManager.undo()
        #expect(self.album() == nil)
    }

    @Test func undoesRatingsAndLikesOneByOne() throws {
        let album = try addAlbum()
        album.tracks = [Track(disc: 1, number: "A1", title: "One"), Track(disc: 1, number: "A2", title: "One")]
        act { history.rate(album, 4) }
        act { history.rate(album, 5) }
        act { history.toggleLike(at: 1, of: album) }
        #expect(album.tracks?.map(\.isLiked) == [nil, true])
        // Deleting then restoring the album keeps them.
        act { history.delete(album) }
        undoManager.undo()
        let restored = try #require(self.album())
        #expect(restored.rating == 5)
        #expect(restored.tracks?.map(\.isLiked) == [nil, true])
        undoManager.undo()
        #expect(restored.tracks?.map(\.isLiked) == [nil, nil])
        undoManager.undo()
        #expect(restored.rating == 4)
        undoManager.undo()
        #expect(restored.rating == nil)
        undoManager.redo()
        #expect(restored.rating == 4)
    }

    @Test func undoGivesTheLikeItsDateBack() throws {
        let album = try addAlbum()
        album.tracks = [Track(disc: 1, number: "A1", title: "One")]
        act { history.toggleLike(at: 0, of: album) }
        let date = try #require(album.tracks?[0].likedAt)
        act { history.toggleLike(at: 0, of: album) }
        #expect(album.tracks?[0].likedAt == nil)
        undoManager.undo()
        #expect(album.tracks?[0].isLiked == true)
        #expect(album.tracks?[0].likedAt == date)
    }

    /// Tracks saved before the likes have no such key.
    @Test func decodesTracksSavedBeforeTheLikes() throws {
        let saved = Data(#"{"disc":1,"number":"A1","title":"One","length":1000}"#.utf8)
        #expect(try JSONDecoder().decode(Track.self, from: saved).isLiked == nil)
    }

    // MARK: Collections

    private func collection(_ id: String) -> AlbumCollection? { CollectionHistory.collection(id, in: context) }

    @discardableResult
    private func addCollection(_ name: String = "Jazz", albums: [String] = []) -> String {
        var copy = CollectionCopy(releaseIDs: albums)
        copy.name = name
        act { history.save(copy, in: context) }
        return copy.collectionID
    }

    /// Undoing a deletion must not lose a new attribute.
    @Test func copiesEveryAttributeOfACollection() {
        let copied = Set(Mirror(reflecting: CollectionCopy()).children.compactMap(\.label))
        let stored = Set(Schema([AlbumCollection.self]).entities[0].attributes.map(\.name))
        #expect(copied == stored)
    }

    @Test func undoesTheCreationChangesAndDeletionOfACollection() throws {
        let id = addCollection(albums: ["a"])
        var copy = CollectionCopy(try #require(collection(id)))
        copy.name = "Soul"
        copy.coverData = Data([1])
        copy.releaseIDs = ["b", "a"]
        act { history.save(copy, in: context) }
        act { history.delete(collection(id)!) }
        #expect(collection(id) == nil)
        undoManager.undo()
        #expect(CollectionCopy(try #require(collection(id))) == copy)
        #expect(history.lastCollectionChange?.kind == .shown)
        undoManager.undo()
        #expect(collection(id)?.name == "Jazz")
        #expect(collection(id)?.coverData == nil)
        #expect(collection(id)?.releaseIDs == ["a"])
        undoManager.undo()
        #expect(collection(id) == nil)
        #expect(history.lastCollectionChange?.kind == .removed)
        undoManager.redo()
        undoManager.redo()
        #expect(CollectionCopy(try #require(collection(id))) == copy)
    }

    @Test func anAlbumCanBeInSeveralCollections() throws {
        let album = try addAlbum()
        let jazz = addCollection(), soul = addCollection("Soul")
        act {
            history.setMembership(of: album, in: collection(jazz)!, to: true)
            history.setMembership(of: album, in: collection(soul)!, to: true)
        }
        #expect(collection(jazz)?.albums(in: [album]).count == 1)
        #expect(collection(soul)?.albums(in: [album]).count == 1)
        // Chosen together, undone together.
        undoManager.undo()
        #expect(collection(jazz)?.releaseIDs == [])
        #expect(collection(soul)?.releaseIDs == [])
    }

    @Test func aDeletedAlbumLeavesItsCollectionsAndComesBackInPlace() throws {
        try addAlbum("a")
        let album = try addAlbum("b")
        try addAlbum("c")
        let id = addCollection(albums: ["a", "b", "c"])
        act { history.delete(album) }
        #expect(collection(id)?.releaseIDs == ["a", "c"])
        undoManager.undo()
        #expect(collection(id)?.releaseIDs == ["a", "b", "c"])
        undoManager.redo()
        #expect(collection(id)?.releaseIDs == ["a", "c"])
    }

    @Test func deletingACollectionKeepsItsAlbums() throws {
        try addAlbum()
        let id = addCollection(albums: ["a"])
        act { history.delete(collection(id)!) }
        #expect(album() != nil)
    }

    @Test func anEditWithoutChangeIsNoAction() throws {
        let album = try addAlbum()
        undoManager.removeAllActions()
        undoManager.beginUndoGrouping()
        history.edit(album) { album.labelStyle = .real }
        #expect(undoManager.undoActionName.isEmpty)
        undoManager.endUndoGrouping()
    }
}

struct ScrollTicksTests {
    private func steps(_ scrolled: CGFloat) -> Int {
        ScrollTicks.steps(scrolled: scrolled, scrollable: 1000, step: 132)
    }

    @Test func oneStepPerAlbumScrolled() {
        let changes = zip(0..<1000, 1...1000).filter { steps(CGFloat($0)) != steps(CGFloat($1)) }
        #expect(changes.count == 8)
        #expect(zip(changes, changes.dropFirst()).allSatisfy { $1.0 - $0.0 == 132 })
    }

    @Test func bouncingDoesNotStep() {
        for beyond in stride(from: CGFloat(0), through: 300, by: 5) {
            #expect(steps(-beyond) == steps(0))
            #expect(steps(1000 + beyond) == steps(1000))
        }
    }

    @Test func shortListNeverSteps() {
        #expect(ScrollTicks.steps(scrolled: 90, scrollable: -200, step: 132) == 0)
    }
}

@MainActor @Suite struct TrackSearchTests {
    private let container: ModelContainer

    init() throws {
        container = try ModelContainer(for: Album.self, AlbumCollection.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func album(_ id: String = "a", tracks: [String]?) -> Album {
        let album = Album(releaseID: id, title: "Discovery", artist: "Daft Punk", format: .vinyl, discs: [.standard])
        album.tracks = tracks?.enumerated().map { Track(disc: 1, number: "A\($0 + 1)", title: $1) }
        container.mainContext.insert(album)
        return album
    }

    @Test func findsAnAlbumByOneOfItsTracks() {
        let album = album(tracks: ["One More Time", "Aérodynamic", "Digital Love"])
        #expect(album.tracks(matching: SearchScope(text: "aerodyn")).map(\.number) == ["A2"])
        // Listed with the tracks, not the albums.
        #expect(!album.matches(SearchScope(text: "aerodyn")))
        #expect(album.tracks(matching: SearchScope(text: "veridis")).isEmpty)
    }

    @Test func artistAndFormatTokensStillNarrowTheSearch() {
        let album = album(tracks: ["Digital Love"])
        #expect(album.tracks(matching: SearchScope(text: "digital", tokens: [.artist])).isEmpty)
        #expect(album.tracks(matching: SearchScope(text: "digital", tokens: [.cd])).isEmpty)
        #expect(album.tracks(matching: SearchScope(text: "digital", tokens: [.vinyl])).count == 1)
    }

    @Test func oneLetterDoesNotSearchTheTracks() {
        #expect(album(tracks: ["Voyager"]).tracks(matching: "v").isEmpty)
    }

    @Test func closestTitlesComeFirst() {
        let albums = [album("a", tracks: ["Breathe", "Around the World"]), album("b", tracks: ["The Way", "Another"])]
        #expect(FoundTrack.all(in: albums, matching: SearchScope(text: "the")).map(\.track.title)
            == ["The Way", "Around the World", "Another", "Breathe"])
    }

    @Test func sameTitleTwiceIsTwoRows() {
        let found = FoundTrack.all(in: [album(tracks: ["Intro", "Intro"])], matching: SearchScope(text: "intro"))
        #expect(found.map(\.number) == ["A1", "A2"])
        #expect(Set(found.map(\.id)).count == 2)
    }

    @Test func pageZoomsOutOfTheTappedRow() {
        let found = FoundTrack.all(in: [album(tracks: ["Intro", "Intro"])], matching: SearchScope(text: "intro"))
        let sources = found.map { AlbumPage($0.album, from: $0.id).zoomSource } + [AlbumPage(found[0].album).zoomSource]
        #expect(Set(sources).count == 3)
        #expect(sources[1] == AnyHashable(found[1].id))
        #expect(sources[2] == AnyHashable(found[0].album.persistentModelID))
    }

    @Test func aCollectionOpenBelowIsNotPiledUpAgain() {
        let album = album("a", tracks: [])
        let row = LibraryPage.album(AlbumPage(album)), inJazz = LibraryPage.album(AlbumPage(album, in: "jazz"))
        #expect(AlbumPage(album).zoomSource != AlbumPage(album, in: "jazz").zoomSource)
        #expect(AlbumPage(album, in: "soul").zoomSource != AlbumPage(album, in: "jazz").zoomSource)

        var path = [row]
        path.openCollection("jazz")
        #expect(path == [row, .collection("jazz")])
        path += [inJazz, .collection("soul")]
        path.openCollection("jazz")
        #expect(path == [row, .collection("jazz")])
        path += [inJazz, .collection("soul")]
        path.closeCollection("jazz")
        #expect(path == [row])
        path.closeCollection("jazz")
        #expect(path == [row])
    }

    @Test func favoritesKeepTheirPositionInTheAlbum() {
        let first = album("a", tracks: ["One", "Two", "Three"]), second = album("b", tracks: ["Four"])
        #expect(FoundTrack.liked(in: [first, second]).isEmpty)
        first.tracks?[2].isLiked = true
        first.tracks?[0].isLiked = true
        second.tracks?[0].isLiked = true
        let liked = FoundTrack.liked(in: [second, first])
        #expect(liked.map(\.track.title) == ["Four", "One", "Three"])
        #expect(liked.map(\.id.index) == [0, 0, 2])
    }

    @Test func numbersWithoutSideHaveAHash() {
        let album = album(tracks: ["One", "Two"])
        album.title = "Album"
        album.tracks?[1].number = "2"
        #expect(FoundTrack.all(in: [album], matching: SearchScope(text: "one")).map(\.albumAndNumber) == ["Album\u{A0}·\u{A0}A1"])
        #expect(FoundTrack.all(in: [album], matching: SearchScope(text: "two")).map(\.albumAndNumber) == ["Album\u{A0}·\u{A0}#2"])
    }

    @Test func favoritesHaveTheirOwnOrders() {
        let first = album("a", tracks: ["Two", "One"]), second = album("b", tracks: ["Three"])
        (first.title, first.artistSortName, first.year) = ("Zebra", "Air", 2001)
        (second.title, second.artistSortName, second.year) = ("Apple", "Muse", 1999)
        first.tracks?[0].isLiked = true // liked before the date was kept
        first.tracks?[1].isLiked = true
        first.tracks?[1].likedAt = Date(timeIntervalSince1970: 1)
        second.tracks?[0].isLiked = true
        second.tracks?[0].likedAt = Date(timeIntervalSince1970: 2)
        let liked = FoundTrack.liked(in: [first, second])
        func titles(_ sort: FavoriteSort) -> [String] { sort.sorted(liked).map(\.track.title) }
        #expect(titles(.title) == ["One", "Three", "Two"])
        #expect(titles(.artist) == ["Two", "One", "Three"])
        #expect(titles(.year) == ["Three", "Two", "One"])
        #expect(titles(.album) == ["Three", "Two", "One"])
        #expect(titles(.recentlyAdded) == ["Three", "One", "Two"])
    }

    @Test func numberTellsTheDiscWhenNeeded() {
        let album = album(tracks: nil)
        album.tracks = [Track(disc: 1, number: "4", title: "One"), Track(disc: 2, number: "4", title: "Two")]
        #expect(FoundTrack.all(in: [album], matching: SearchScope(text: "two")).map(\.number) == ["2-4"])
    }

    @Test func apostrophesAreAlike() {
        let album = album(tracks: ["Don\u{2019}t Stop"])
        #expect(album.tracks(matching: "don't").count == 1)
        #expect(album.tracks(matching: "DON\u{2019}T s").count == 1)
        let title = "Ça c\u{2019}est Don\u{2019}t"
        #expect(title.rangeOfSearch("don't").map { String(title[$0]) } == "Don\u{2019}t")
    }

    @Test func completionProposesTracksLast() {
        let albums = [(artist: "Daft Punk", title: "Discovery"), (artist: "Muse", title: "Drones")]
        let tracks = [["Digital Love", "Digital Love"], ["Drill Sergeant"]]
        #expect(CollectionCompletion.best(for: "digi", in: albums, tracks: tracks)
            == CollectionCompletion(kind: .track, text: "Digital Love", count: 1))
        #expect(CollectionCompletion.best(for: "dr", in: albums, tracks: tracks)?.kind == .title)
    }

    @Test func missingTracksAreFetchedOnce() async {
        let known = album("known", tracks: ["Voyager"]), missing = album("missing", tracks: nil)
        let manual = album(Album.manualIDPrefix + "x", tracks: nil)
        var asked: [String] = []
        await AlbumImporter.enrichMissingTracks(in: container.mainContext) { album in
            asked.append(album.releaseID)
            return [Track(disc: 1, number: "1", title: "Face to Face")]
        }
        #expect(asked == ["missing"])
        #expect(missing.tracks?.map(\.title) == ["Face to Face"])
        #expect(known.tracks?.map(\.title) == ["Voyager"])
        #expect(manual.tracks == nil)
    }

    @Test func offlineGivesUpAfterAFewAlbums() async {
        for index in 0..<10 { _ = album("\(index)", tracks: nil) }
        var asked = 0
        await AlbumImporter.enrichMissingTracks(in: container.mainContext) { _ in
            asked += 1
            throw URLError(.notConnectedToInternet)
        }
        #expect(asked == 3)
    }

    /// Typing stays smooth with a big collection: a key press reads the tracks a few times.
    @Test func bigCollectionIsSearchedQuickly() throws {
        for index in 0..<500 { _ = album("\(index)", tracks: (0..<15).map { "Some track title \($0)" }) }
        try container.mainContext.save()
        let albums = try container.mainContext.fetch(FetchDescriptor<Album>())
        let time = ContinuousClock().measure { _ = FoundTrack.all(in: albums, matching: SearchScope(text: "title 14")) }
        print("SEARCH500 \(time)")
        #expect(time < .seconds(1))
    }
}
