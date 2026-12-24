import SwiftData
import SwiftUI

/// Live MusicBrainz search for the search tab. Typing a title / artist searches vinyl and CD
/// releases (narrowed by the Vinyl, CD and Artist tokens); typing digits searches a barcode. Owned by the list (an empty List section is never
/// built, so it can't run its own task).
@Observable
final class OnlineReleaseSearch {
    enum Phase: Equatable {
        case idle, loading
        case loaded(ReleaseResults)
        case failed(String)

        static func == (lhs: Phase, rhs: Phase) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle), (.loading, .loading): true
            case let (.loaded(l), .loaded(r)): l.luceneQuery == r.luceneQuery && l.releases.map(\.id) == r.releases.map(\.id)
            case let (.failed(l), .failed(r)): l == r
            default: false
            }
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var isLoadingMore = false
    /// What was searched, to prefill the manual form.
    private(set) var lookup: ReleaseLookup?

    /// MusicBrainz asks for at most one request per second: wait for a real pause in typing.
    private static let debounce = Duration.milliseconds(800)

    func load(_ scope: SearchScope) async {
        guard scope.includesMusicBrainz else { phase = .idle; return }
        do {
            try await Task.sleep(for: Self.debounce)
            phase = .loading
            let client = MusicBrainzClient.shared
            let lookup = ReleaseLookup(input: scope.query)
            self.lookup = lookup
            let results = switch lookup {
            case .barcode(let code): try await client.releases(barcode: code)
            case .text(let text):
                try await client.releases(matching: text, format: scope.format, artistOnly: scope.artistOnly)
            }
            phase = .loaded(results.vinylAndCDFirst)
        } catch is CancellationError {
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func loadMore() async {
        guard case .loaded(let results) = phase, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let more = try? await MusicBrainzClient.shared.more(results),
              case .loaded(let current) = phase, current.luceneQuery == results.luceneQuery
        else { return }
        phase = .loaded(more.vinylAndCDFirst)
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
    @State private var addingManually: ReleaseLookup?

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
            case .loaded(let results) where results.releases.isEmpty:
                Text("Nothing found on MusicBrainz.")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                manualAddButton
            case .loaded(let results):
                let owned = Set(albums.map(\.releaseID))
                ForEach(results.releases) { release in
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
                if results.hasMore {
                    MoreResultsButton(isLoading: search.isLoadingMore) { await search.loadMore() }
                        .listRowBackground(Color.clear)
                }
                manualAddButton
            }
        } header: {
            if search.phase != .idle {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add from MusicBrainz")
                    if case .loaded(let results) = search.phase, !results.releases.isEmpty {
                        ReleaseMatchNote(match: results.match)
                            .textCase(nil)
                            .font(.footnote)
                    }
                }
            }
        }
        .sheet(item: $addingManually) { lookup in
            ManualAlbumForm(lookup: lookup) {}
        }
        .sensoryFeedback(.success, trigger: added)
        .formatChoice(for: $choosingFormat) { release, format in await add(release, as: format) }
    }

    private var manualAddButton: some View {
        Button("Not Listed? Add It Manually", systemImage: "square.and.pencil") {
            addingManually = search.lookup ?? .text("")
        }
        .listRowBackground(Color.clear)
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
