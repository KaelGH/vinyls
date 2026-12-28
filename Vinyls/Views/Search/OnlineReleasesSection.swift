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
            case let (.loaded(l), .loaded(r)): l.luceneQuery == r.luceneQuery && l.releases == r.releases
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
            let lookup = ReleaseLookup(input: scope.query)
            self.lookup = lookup
            let results = switch lookup {
            case .barcode(let code): try await ReleaseSearch.releases(barcode: code)
            case .text(let text):
                try await ReleaseSearch.releases(matching: text, format: scope.format, artistOnly: scope.artistOnly)
            }
            phase = .loaded(results.vinylAndCDFirst)
            await addCovers()
        } catch is CancellationError {
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func loadMore() async {
        guard case .loaded(let results) = phase, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let more = try? await ReleaseSearch.more(results),
              case .loaded(let current) = phase, current.luceneQuery == results.luceneQuery
        else { return }
        phase = .loaded(more.vinylAndCDFirst)
        Task { await addCovers() }
    }

    /// The Discogs catalogue has no pictures: they come a moment later, through MusicBrainz.
    private func addCovers() async {
        guard case .loaded(let results) = phase,
              let covered = await ReleaseSearch.addingAlbums(to: results), !Task.isCancelled,
              case .loaded(let current) = phase, current.luceneQuery == results.luceneQuery,
              current.releases.count == covered.releases.count
        else { return }
        phase = .loaded(covered)
    }
}

/// MusicBrainz results shown under the collection matches in the search tab.
/// Tapping a release adds it to the collection.
struct OnlineReleasesSection: View {
    let search: OnlineReleaseSearch
    let onAdded: (Album) -> Void

    @Query private var albums: [Album]
    @Environment(\.modelContext) private var modelContext

    @State private var importing: MBRelease.ID?
    /// Release waiting for the user to say which format they own.
    @State private var choosingFormat: MBRelease?
    @State private var added: MBRelease.ID?
    @AppStorage("search.showsOnline") private var isExpanded = true
    @State private var addingManually: ReleaseLookup?

    var body: some View {
        Section {
            switch search.phase {
            case .idle:
                EmptyView()
            case _ where !isExpanded:
                EmptyView()
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Searching…").foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
            case .failed(let error):
                Label(error, systemImage: "wifi.exclamationmark")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            case .loaded(let results) where results.releases.isEmpty:
                Text("Nothing found online.")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                manualAddButton
            case .loaded(let results):
                let owned = OwnedReleases(albums)
                ForEach(results.releases) { release in
                    let isOwned = owned.contains(release)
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
                    if case .loaded(let results) = search.phase, case .catalog = results.source {
                        ResultsSectionHeader(title: "Add from Discogs", isExpanded: $isExpanded)
                    } else {
                        ResultsSectionHeader(title: "Add a Record", isExpanded: $isExpanded)
                    }
                    if isExpanded, case .loaded(let results) = search.phase, !results.releases.isEmpty {
                        ReleaseMatchNote(match: results.match)
                            .textCase(nil)
                            .font(.footnote)
                    }
                }
            }
        }
        .sheet(item: $addingManually) { lookup in
            ManualAlbumForm(lookup: lookup, onAdded: onAdded)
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
        if case .added(let album) = await AlbumImporter.importRelease(release, as: format, into: modelContext) {
            added = release.id
            onAdded(album)
        }
    }
}
