#if DEBUG
import SwiftData
import SwiftUI

/// In-memory albums for SwiftUI previews (no network, no covers).
enum PreviewData {
    static let container: ModelContainer = {
        let container = try! ModelContainer(for: Album.self, AlbumCollection.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let red = RGBColor(hex: 0xF21E1D), green = RGBColor(hex: 0x30B94A), gold = RGBColor(hex: 0xFFC95E)
        let samples = [
            Album(releaseID: "1", title: "Minecraft Volume Alpha", artist: "C418", year: 2015, format: .vinyl, discs: [Disc(color: green)]),
            Album(releaseID: "2", title: "Minecraft Volume Beta", artist: "C418", year: 2020, format: .vinyl,
                  discs: Array(repeating: Disc(color: red, splatter: RGBColor(hex: 0xD9D31D)), count: 2)),
            Album(releaseID: "3", title: "Discovery", artist: "Daft Punk", year: 2001, format: .vinyl, discs: [.standard, .standard]),
            Album(releaseID: "4", title: "mau5ville Level Complete", artist: "Deadmau5", year: 2020, format: .vinyl,
                  discs: [Disc(color: gold), Disc(color: red, isTranslucent: true), Disc(color: green)]),
            Album(releaseID: "5", title: "Interstellar", artist: "Hans Zimmer", year: 2014, format: .vinyl, discs: Array(repeating: .standard, count: 4)),
            Album(releaseID: "6", title: "Drones", artist: "Muse", year: 2015, format: .cd, discs: [.standard]),
        ]
        samples.forEach(container.mainContext.insert)
        return container
    }()
}

/// Launch with `-demo` to fill an empty store with real MusicBrainz releases
/// (handy in the simulator, which has no camera).
enum DemoData {
    static let queries = [
        "release:(Minecraft Volume Alpha) AND artist:C418 AND " + MusicBrainzClient.vinylFormats,
        "release:(Minecraft AND Volume AND Beta) AND artist:C418 AND " + MusicBrainzClient.vinylFormats,
        "release:(Vexillology) AND artist:Deadmau5 AND " + MusicBrainzClient.vinylFormats,
        "release:(Rose Fluo) AND " + MusicBrainzClient.vinylFormats,
        "release:\"Discovery\" AND artist:\"Daft Punk\" AND " + MusicBrainzClient.vinylFormats,
        "release:\"Random Access Memories\" AND artist:\"Daft Punk\" AND " + MusicBrainzClient.vinylFormats,
        "release:\"Interstellar\" AND artist:\"Hans Zimmer\" AND " + MusicBrainzClient.vinylFormats,
        "release:\"Drones\" AND artist:\"Muse\" AND " + MusicBrainzClient.cdFormats,
        "release:\"Their Law\" AND artist:\"The Prodigy\" AND " + MusicBrainzClient.vinylFormats,
    ]

    static func importIfRequested(into context: ModelContext) async {
        guard ProcessInfo.processInfo.arguments.contains("-demo") else { return }
        for query in queries {
            guard let releases = try? await MusicBrainzClient.shared.search(query).releases else { continue }
            // Prefer a colored pressing to showcase the artwork.
            let release = releases.first { SupportColorParser.discs(from: $0.disambiguation, count: 1).first?.color != nil }
                ?? releases.first
            if let release { _ = await AlbumImporter.importRelease(release, into: context) }
        }
    }
}
#endif
