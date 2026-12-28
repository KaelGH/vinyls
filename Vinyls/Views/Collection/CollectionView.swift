import SwiftData
import SwiftUI

enum CollectionSort: String, CaseIterable, Identifiable {
    case artist, title, year, rating, recentlyAdded

    var id: Self { self }

    var label: LocalizedStringResource {
        switch self {
        case .artist: "Artist"
        case .title: "Title"
        case .year: "Year"
        case .rating: "Rating"
        case .recentlyAdded: "Recently Added"
        }
    }

    var systemImage: String {
        switch self {
        case .artist: "music.mic"
        case .title: "textformat"
        case .year: "calendar"
        case .rating: "star"
        case .recentlyAdded: "clock"
        }
    }
}

/// The "Collection" screen: a plain list of albums with an A–Z section index.
/// Also used by the search tab with an active `search`: matching albums of the collection,
/// then matching records on MusicBrainz to add.
struct CollectionView: View {
    var search = SearchScope(text: "")
    var onScan: (() -> Void)?
    /// Album just added: the list scrolls to it, then `onRevealed` opens it from its row.
    var revealing: Album?
    var onRevealed: (Album) -> Void = { _ in }
    /// A record was added from the online results.
    var onAdded: (Album) -> Void = { _ in }
    /// A track found by the search was tapped: opens its album.
    var onOpen: (AlbumPage) -> Void = { _ in }

    @Query private var albums: [Album]
    @AppStorage("collection.sort") private var sort: CollectionSort = .artist
    @State private var choosingIcon = false
    @AppStorage("search.showsAlbums") private var showsAlbums = true
    @AppStorage("collection.format") private var formatFilter: String = "all"
    @State private var editing: Album?
    @State private var onlineSearch = OnlineReleaseSearch()
    @Namespace private var zoom
    /// Row of the last page opened, hidden in the list while the page covers it.
    @State private var openSource: AnyHashable?
    @State private var zoomPhase = ZoomPhase.closed

    private var isSearching: Bool { search.isActive }

    var body: some View {
        ScrollViewReader { proxy in
            list(proxy).task(id: revealing?.releaseID) {
                guard let album = revealing else { return }
                do {
                    // The row must be there and at rest: the page zooms out of it.
                    try await Task.sleep(for: .milliseconds(150))
                    proxy.scrollTo(album.id, anchor: .center)
                    try await Task.sleep(for: .milliseconds(450))
                } catch { return }
                guard album.modelContext != nil else { return } // the addition was undone
                onRevealed(album)
            }
            .onChange(of: CollectionHistory.shared.lastChange) { _, change in
                if let change, change.kind == .shown { reveal(change.releaseID, with: proxy) }
            }
        }
    }

    /// Shows the album an undo or redo just brought back or changed.
    private func reveal(_ releaseID: String, with proxy: ScrollViewProxy) {
        Task {
            // The list has the row by then.
            try? await Task.sleep(for: .milliseconds(150))
            guard let album = albums.first(where: { $0.releaseID == releaseID }) else { return }
            if !isSearching, formatFilter != "all", formatFilter != album.format.rawValue { formatFilter = "all" }
            withAnimation { proxy.scrollTo(album.id, anchor: .center) }
        }
    }

    @ViewBuilder
    private func list(_ proxy: ScrollViewProxy) -> some View {
        let sections = isSearching ? Self.merged(makeSections()) : makeSections()
        let tracks = isSearching ? foundTracks : []

        List {
            ForEach(sections) { section in
                Section {
                    ForEach(isSearching && !showsAlbums ? [] : section.albums) { album in
                        NavigationLink(value: AlbumPage(album)) {
                            AlbumRow(album: album, zoomNamespace: zoom, showsBarcode: isBarcodeTyped)
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            // 32 pt between albums like the mockups, mostly below: List rows clip their
                            // content, so the cover's drop shadow (~22 pt below) needs room inside the row.
                            .listRowInsets(EdgeInsets(top: 4, leading: 24, bottom: 28, trailing: 28))
                            .swipeActions { deleteButton(album) }
                            .swipeActions(edge: .leading) { editButton(album).tint(.indigo) }
                            .accessibilityAction(named: "Edit Discs") { editing = album }
                            .contextMenu { contextMenu(album) }
                    }
                } header: {
                    // While searching, the matches form one titled section, above the tracks and the online records.
                    if isSearching {
                        ResultsSectionHeader(title: "Albums", count: section.albums.count, isExpanded: $showsAlbums)
                    }
                }
                .sectionIndexLabel(section.indexLabel)
            }
            if !tracks.isEmpty {
                FoundTracksSection(tracks: tracks, query: search.query, zoomNamespace: zoom) { found in
                    onOpen(AlbumPage(found.album, from: found.id))
                }
            }
            if search.includesMusicBrainz {
                OnlineReleasesSection(search: onlineSearch, onAdded: onAdded)
            }
        }
        .listStyle(.plain)
        .contentMargins(.bottom, BarTouchGuard.bottomMargin, for: .scrollContent)
        // Not in search results: the online records below the albums don't tick.
        .scrollTicks(enabled: !isSearching)
        .discsRollViewport()
        // The list is transparent: the app background (RootView) shows through.
        .scrollContentBackground(.hidden)
        .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        // While searching, the keyboard goes away as soon as the results scroll, as in Photos.
        .scrollDismissesKeyboard(.immediately)
        .listSectionIndexVisibility(sort.usesIndex ? .visible : .hidden)
        .animation(.default, value: sort)
        .overlay { emptyState(isEmpty: sections.isEmpty && tracks.isEmpty) }
        .task(id: search.onlineKey) { await onlineSearch.load(search) }
        // Photos-style title: large, left-aligned on the same row as the toolbar actions,
        // and fixed (it doesn't move or resize while the list scrolls).
        .navigationTitle("Collection")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .navigationDestination(for: AlbumPage.self) { page in
            AlbumDetailView(album: page.album)
                .navigationTransition(.zoom(sourceID: page.zoomSource, in: zoom))
                .onAppear { openSource = page.zoomSource }
                // Rating it moves its row: the list follows, for the page to zoom back into it.
                .onChange(of: page.album.rating) {
                    if sort == .rating, !isSearching { reveal(page.album.releaseID, with: proxy) }
                }
        }
        // Watched from the list, which is on screen before the album page is: the page only joins
        // the window after the first frames of the zoom.
        .flatZoomTransition { zoomPhase = $0 }
        .environment(\.openZoomSource, openSource)
        .environment(\.zoomPhase, zoomPhase)
        .sheet(item: $editing) { album in
            DiscEditor(album: album)
        }
        .sheet(isPresented: $choosingIcon) { AppIconPicker() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Text("Collection")
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) { filterMenu }
        }
    }

    // MARK: Data

    private struct AlbumSection: Identifiable {
        let id: String
        let indexLabel: String?
        let albums: [Album]
    }

    private func makeSections() -> [AlbumSection] {
        // A Vinyl / CD token wins over the list's format filter while searching.
        let format = search.format ?? MediaFormat(rawValue: formatFilter)
        let filtered = albums.filter { album in
            (format == nil || album.format == format) && album.matches(search)
        }

        switch sort {
        case .artist, .title:
            let key: (Album) -> String = sort == .artist ? \.artistSortName : \.title
            let sorted = filtered.sorted {
                let order = key($0).localizedStandardCompare(key($1))
                return order == .orderedSame ? ($0.year ?? 0) < ($1.year ?? 0) : order == .orderedAscending
            }
            let grouped = Dictionary(grouping: sorted) { Album.indexLetter(for: key($0)) }
            return grouped.keys
                .sorted { $0 == "#" ? false : $1 == "#" ? true : $0 < $1 }
                .map { AlbumSection(id: $0, indexLabel: $0, albums: grouped[$0] ?? []) }
        case .year:
            let sorted = filtered.sorted { ($0.year ?? .max) < ($1.year ?? .max) }
            return sorted.isEmpty ? [] : [AlbumSection(id: "all", indexLabel: nil, albums: sorted)]
        case .rating:
            // Best first, then the albums without a rating.
            let sorted = filtered.sorted {
                guard $0.rating == $1.rating else { return ($0.rating ?? 0) > ($1.rating ?? 0) }
                let order = $0.artistSortName.localizedStandardCompare($1.artistSortName)
                return order == .orderedSame ? ($0.year ?? 0) < ($1.year ?? 0) : order == .orderedAscending
            }
            return sorted.isEmpty ? [] : [AlbumSection(id: "all", indexLabel: nil, albums: sorted)]
        case .recentlyAdded:
            let sorted = filtered.sorted { $0.addedAt > $1.addedAt }
            return sorted.isEmpty ? [] : [AlbumSection(id: "all", indexLabel: nil, albums: sorted)]
        }
    }

    private var foundTracks: [FoundTrack] {
        let format = search.format ?? MediaFormat(rawValue: formatFilter)
        return FoundTrack.all(in: albums.filter { format == nil || $0.format == format }, matching: search)
    }

    /// Albums then show their barcode, to compare editions with the record in hand.
    private var isBarcodeTyped: Bool {
        search.query.count >= 4 && search.query.allSatisfy { $0.isNumber || $0 == " " }
    }

    private static func merged(_ sections: [AlbumSection]) -> [AlbumSection] {
        let albums = sections.flatMap(\.albums)
        return albums.isEmpty ? [] : [AlbumSection(id: "search", indexLabel: nil, albums: albums)]
    }

    // MARK: Toolbar & menus

    private var filterMenu: some View {
        Menu {
            Picker("Sort By", selection: $sort) {
                ForEach(CollectionSort.allCases) { sort in
                    Label(sort.label, systemImage: sort.systemImage).tag(sort)
                }
            }
            Picker("Format", selection: $formatFilter) {
                Text("All Formats").tag("all")
                ForEach(MediaFormat.allCases) { format in
                    Text(format.label).tag(format.rawValue)
                }
            }
            Section {
                Button("App Icon", systemImage: "app.badge") { choosingIcon = true }
            }
        } label: {
            Label("Sort and Filter", systemImage: "line.3.horizontal.decrease")
        }
    }

    private func editButton(_ album: Album) -> some View {
        Button("Edit Discs", systemImage: "paintpalette") { editing = album }
    }

    /// No confirmation: shaking the iPhone undoes it.
    private func deleteButton(_ album: Album) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { CollectionHistory.shared.delete(album) }
    }

    @ViewBuilder
    private func contextMenu(_ album: Album) -> some View {
        editButton(album)
        if let id = album.discogsID, let url = URL(string: "https://www.discogs.com/release/\(id)") {
            Link(destination: url) {
                Label("View on Discogs", systemImage: "safari")
            }
        } else if let id = album.musicBrainzID, let url = URL(string: "https://musicbrainz.org/release/\(id)") {
            Link(destination: url) {
                Label("View on MusicBrainz", systemImage: "safari")
            }
        }
        deleteButton(album)
    }

    @ViewBuilder
    private func emptyState(isEmpty: Bool) -> some View {
        if isEmpty, isSearching, !search.includesMusicBrainz {
            // Collection-only search (or text too short for MusicBrainz) with no match.
            ContentUnavailableView.search(text: search.query)
        } else if isEmpty, !isSearching {
            if formatFilter != "all" {
                ContentUnavailableView {
                    Label("No Matching Records", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Change the format filter to see the rest of your collection.")
                }
            } else {
                ContentUnavailableView {
                    Label("No Records Yet", systemImage: "music.note.square.stack")
                } description: {
                    Text("Scan the barcode of a vinyl or a CD to add it to your collection.")
                } actions: {
                    if let onScan {
                        Button("Scan a Barcode", systemImage: "barcode.viewfinder", action: onScan)
                            .buttonStyle(.glassProminent)
                    }
                }
            }
        }
    }
}

private extension CollectionSort {
    var usesIndex: Bool { self == .artist || self == .title }
}

#if DEBUG
#Preview {
    NavigationStack {
        CollectionView()
    }
    .modelContainer(PreviewData.container)
}
#endif
