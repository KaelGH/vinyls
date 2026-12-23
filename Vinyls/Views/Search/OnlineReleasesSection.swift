import SwiftData
import SwiftUI

/// Live MusicBrainz search for the search tab. Typing a title / artist searches vinyl and CD
/// releases (narrowed by the Vinyl, CD and Artist tokens); typing digits searches a barcode. Owned by the list (an empty List section is never
/// built, so it can't run its own task).
@Observable
final class OnlineReleaseSearch {
    enum Phase: Equatable {
        case idle, loading
        case loaded([MBRelease])
        case failed(String)
    }

    private(set) var phase: Phase = .idle

    /// MusicBrainz asks for at most one request per second: wait for a real pause in typing.
    private static let debounce = Duration.milliseconds(800)

    func load(_ scope: SearchScope) async {
        guard scope.includesMusicBrainz else { phase = .idle; return }
        do {
            try await Task.sleep(for: Self.debounce)
            phase = .loading
            let client = MusicBrainzClient.shared
            var releases = switch ReleaseLookup(input: scope.query) {
            case .barcode(let code): try await client.releases(barcode: code)
            case .text(let text):
                try await client.releases(matching: text, format: scope.format, artistOnly: scope.artistOnly)
            }
            if let format = scope.format { releases = releases.filter { $0.format == format } }
            // Vinyl and CD first: they are what this app displays.
            phase = .loaded(releases.sorted { ($0.format != nil) && ($1.format == nil) })
        } catch is CancellationError {
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

/// MusicBrainz results shown under the collection matches in the search tab.
/// Tapping a release adds it to the collection.
struct OnlineReleasesSection: View {
    let search: OnlineReleaseSearch

    @Query private var albums: [Album]
    @Environment(\.modelContext) private var modelContext

    @State private var importing: MBRelease.ID?
    /// Release waiting for the user to say which format they own.
    @State private var choosingFormat: MBRelease?
    @State private var added: MBRelease.ID?

    var body: some View {
        Section {
            switch search.phase {
            case .idle:
                EmptyView()
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Searching MusicBrainz…").foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
            case .failed(let error):
                Label(error, systemImage: "wifi.exclamationmark")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            case .loaded(let releases) where releases.isEmpty:
                Text("No vinyl or CD found on MusicBrainz.")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            case .loaded(let releases):
                let owned = Set(albums.map(\.releaseID))
                ForEach(releases) { release in
                    let isOwned = owned.contains(release.id)
                    Button { choose(release) } label: {
                        ReleaseRow(
                            release: release,
                            showsCover: true,
                            state: importing == release.id ? .importing : isOwned ? .owned : .available
                        )
                    }
                    // List buttons tint their whole label with the accent color: keep text in label colors.
                    .foregroundStyle(.primary)
                    .disabled(importing != nil || isOwned)
                    .listRowBackground(Color.clear)
                }
            }
        } header: {
            if search.phase != .idle {
                Text("Add from MusicBrainz")
            }
        }
        .sensoryFeedback(.success, trigger: added)
        .formatChoice(for: $choosingFormat) { release, format in await add(release, as: format) }
    }

    private func choose(_ release: MBRelease) {
        if release.format == nil {
            choosingFormat = release
        } else {
            Task { await add(release) }
        }
    }

    private func add(_ release: MBRelease, as format: MediaFormat? = nil) async {
        importing = release.id
        defer { importing = nil }
        if case .added = await AlbumImporter.importRelease(release, as: format, into: modelContext) {
            added = release.id
        }
    }
}
