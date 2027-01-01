import SwiftData
import SwiftUI

/// What the "Albums" screen lists.
enum CollectionContent: String {
    case albums, favoriteTracks
}

enum CollectionSort: String, CaseIterable, Identifiable {
    case title, artist, year, rating, recentlyAdded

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

/// The "Albums" screen: a plain list of albums, or of the liked tracks, with an A–Z section index.
/// Also used by the search tab with an active `search`: matching albums of the collection,
/// then matching records on MusicBrainz to add.
struct CollectionView: View {
    var search = SearchScope(text: "")
    /// The search tab lists the whole collection too, before anything is typed.
    var isSearchTab = false
    var onScan: (() -> Void)?
    /// Album just added: the list scrolls to it, then `onRevealed` opens it from its row.
    var revealing: Album?
    var onRevealed: (Album) -> Void = { _ in }
    /// A record was added from the online results.
    var onAdded: (Album) -> Void = { _ in }
    /// A track found by the search was tapped: opens its album.
    var onOpen: (AlbumPage) -> Void = { _ in }

    @Query private var albums: [Album]
    @AppStorage("collection.content") private var content: CollectionContent = .albums
    @AppStorage("collection.sort") private var sort: CollectionSort = .artist
    @AppStorage("favorites.sort") private var favoriteSort: FavoriteSort = .recentlyAdded
    @State private var choosingIcon = false
    @AppStorage("search.showsAlbums") private var showsAlbums = true
    @AppStorage("collection.format") private var formatFilter: String = "all"
    @State private var editing: Album?
    @State private var addingToCollection: Album?
    @State private var onlineSearch = OnlineReleaseSearch()
    @Namespace private var zoom
    /// Row of the last page opened, hidden in the list while the page covers it.
    @State private var openSource: AnyHashable?
    @State private var zoomPhase = ZoomPhase.closed

    private var isSearching: Bool { search.isActive }
    private var showsFavorites: Bool { content == .favoriteTracks && !isSearchTab }
    /// In one section that folds, from the start in the search tab.
    private var foldsAlbums: Bool { isSearchTab || isSearching }

    var body: some View {
        // Not inside the reader: on iOS 18 it is updated alone when an album changes, and crashes
        // as `albums` is fetched again there.
        let sections = showsFavorites ? [] : foldsAlbums ? Self.merged(makeSections()) : makeSections()
        let favorites = showsFavorites ? makeFavoriteSections() : []
        let tracks = isSearching ? foundTracks : []

        ScrollViewReader { proxy in
            list(proxy, sections, favorites, tracks).task(id: revealing?.releaseID) {
                guard let album = revealing else { return }
                content = .albums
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
                if let change, change.kind == .shown { reveal(change.releaseID, trackIndex: change.trackIndex, with: proxy) }
            }
        }
    }

    /// Shows the album an undo or redo just brought back or changed.
    private func reveal(_ releaseID: String, trackIndex: Int? = nil, with proxy: ScrollViewProxy) {
        if showsFavorites {
            if let trackIndex {
                if let album = albums.first(where: { $0.releaseID == releaseID }),
                   formatFilter != "all", formatFilter != album.format.rawValue { formatFilter = "all" }
                revealTrack(FoundTrack.ID(releaseID: releaseID, index: trackIndex), with: proxy)
                return
            }
            // Not under an open page, which closes into its track.
            guard zoomPhase == .closed else { return }
            content = .albums
        }
        Task {
            // The list has the row by then.
            try? await Task.sleep(for: .milliseconds(150))
            guard let album = albums.first(where: { $0.releaseID == releaseID }) else { return }
            if !isSearching, formatFilter != "all", formatFilter != album.format.rawValue { formatFilter = "all" }
            withAnimation { proxy.scrollTo(album.id, anchor: .center) }
        }
    }

    private func revealTrack(_ id: FoundTrack.ID, with proxy: ScrollViewProxy) {
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation { proxy.scrollTo(id, anchor: .center) }
        }
    }

    @ViewBuilder
    private func list(
        _ proxy: ScrollViewProxy, _ sections: [AlbumSection], _ favorites: [TrackSection], _ tracks: [FoundTrack]
    ) -> some View {
        List {
            ForEach(sections) { section in
                Section {
                    ForEach(foldsAlbums && !showsAlbums ? [] : section.albums) { album in
                        RowLink(value: .album(AlbumPage(album))) {
                            AlbumRow(album: album, zoomNamespace: zoom, showsBarcode: isBarcodeTyped)
                        }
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
                    // In the search, the albums form one titled section, above the tracks and the online records.
                    if foldsAlbums {
                        ResultsSectionHeader(title: "Albums", count: section.albums.count, isExpanded: $showsAlbums)
                    }
                }
                .indexLabel(section.indexLabel)
            }
            ForEach(favorites) { section in
                Section {
                    ForEach(section.tracks) { found in favoriteRow(found) }
                }
                // Rows already have one below.
                .listSectionSeparator(.hidden, edges: .top)
                .indexLabel(section.indexLabel)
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
        .listSectionSpacing(foldsAlbums ? .custom(ResultsSectionHeader.sectionSpacing) : .default)
        // Another list, from its top.
        .id(showsFavorites)
        .contentMargins(.bottom, BarTouchGuard.bottomMargin, for: .scrollContent)
        // Not in search results: the online records below the albums don't tick.
        .scrollTicks(enabled: !isSearching, showsTracks: showsFavorites)
        // The discs stay out while searching: the results are there to be read.
        .discsRollViewport(enabled: !isSearchTab)
        // The list is transparent: the app background (RootView) shows through.
        .scrollContentBackground(.hidden)
        .softScrollEdges([.top, .bottom])
        // While searching, the keyboard goes away as soon as the results scroll, as in Photos.
        .scrollDismissesKeyboard(.immediately)
        .sectionIndex(
            sections.compactMap(\.indexLabel) + favorites.compactMap(\.indexLabel),
            isVisible: showsFavorites ? favoriteSort.usesIndex : sort.usesIndex
        ) { label in
            if let album = sections.first(where: { $0.indexLabel == label })?.albums.first {
                proxy.scrollTo(album.id, anchor: .top)
            } else if let track = favorites.first(where: { $0.indexLabel == label })?.tracks.first {
                proxy.scrollTo(track.id, anchor: .top)
            }
        }
        .steadySectionIndex()
        .animation(.default, value: sort)
        .animation(.default, value: favoriteSort)
        .overlay { emptyState(isEmpty: sections.isEmpty && favorites.isEmpty && tracks.isEmpty) }
        .task(id: search.onlineKey) { await onlineSearch.load(search) }
        // Photos-style title: large, left-aligned on the same row as the toolbar actions,
        // and fixed (it doesn't move or resize while the list scrolls).
        // Also names this page in the back button's menu.
        .navigationTitle(isSearchTab ? "search.title" : showsFavorites ? "Favorite Tracks" : "Albums")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .navigationDestination(for: LibraryPage.self) { page in
            switch page {
            case .collection(let id): CollectionPage(collectionID: id, zoom: zoom, openSource: openSource)
            case .album(let page):
                AlbumDetailView(album: page.album, startsAsInList: !isSearchTab || page.collectionID != nil)
                    .navigationTransition(.zoom(sourceID: page.zoomSource, in: zoom))
                    .onAppear { openSource = page.zoomSource }
                    // Rating it moves its row: the list follows, for the page to zoom back into it.
                    .onChange(of: page.album.rating) {
                        if sort == .rating, !isSearching, !showsFavorites { reveal(page.album.releaseID, with: proxy) }
                    }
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
        .sheet(item: $addingToCollection) { AddToCollectionSheet(album: $0) }
        .sheet(isPresented: $choosingIcon) { AppIconPicker() }
        .toolbar {
            // The search only shows its bar while it opens, above a section with the same title.
            if !isSearchTab {
                ToolbarItem(placement: .topBarLeading) {
                    Text(showsFavorites ? "Favorite Tracks" : "Albums")
                        .font(.largeTitle.bold())
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityAddTraits(.isHeader)
                }
                .withoutSharedBackground()
            }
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
                .sorted(by: Self.isIndexLetter(_:before:))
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

    private struct TrackSection: Identifiable {
        let id: String
        let indexLabel: String?
        let tracks: [FoundTrack]
    }

    private func makeFavoriteSections() -> [TrackSection] {
        let format = MediaFormat(rawValue: formatFilter)
        let tracks = favoriteSort.sorted(FoundTrack.liked(in: albums.filter { format == nil || $0.format == format }))
        guard favoriteSort.usesIndex else {
            return tracks.isEmpty ? [] : [TrackSection(id: "all", indexLabel: nil, tracks: tracks)]
        }
        let grouped = Dictionary(grouping: tracks) { favoriteSort.indexLetter(for: $0) ?? "#" }
        return grouped.keys
            .sorted(by: Self.isIndexLetter(_:before:))
            .map { TrackSection(id: $0, indexLabel: $0, tracks: grouped[$0] ?? []) }
    }

    /// "#" goes last.
    private static func isIndexLetter(_ first: String, before second: String) -> Bool {
        first == "#" ? false : second == "#" ? true : first < second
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
            // As in Photos: what is listed in large buttons, then how.
            ControlGroup {
                contentButton("Albums", systemImage: "square.stack", .albums)
                contentButton("Favorite Tracks", systemImage: "heart", .favoriteTracks)
            }
            // Not a `Picker`: in a menu it hides the section's title.
            Section("Sort:") {
                if content == .favoriteTracks {
                    ForEach(FavoriteSort.allCases) { value in
                        Toggle(isOn: Binding { favoriteSort == value } set: { _ in favoriteSort = value }) {
                            Label(value.label, systemImage: value.systemImage)
                        }
                    }
                } else {
                    ForEach(CollectionSort.allCases) { value in
                        Toggle(isOn: Binding { sort == value } set: { _ in sort = value }) {
                            Label(value.label, systemImage: value.systemImage)
                        }
                    }
                }
            }
            Section {
                Menu {
                    formatButton("All Formats", systemImage: "square.stack", "all")
                    ForEach(MediaFormat.allCases) { format in
                        formatButton(format.label, systemImage: format == .cd ? "opticaldisc" : "record.circle", format.rawValue)
                    }
                } label: {
                    // Checked when only some of the albums are listed.
                    if formatFilter != "all", let icon = UIImage.checkedMenuIcon("opticaldisc") {
                        Label { Text("Format") } icon: { Image(uiImage: icon) }
                    } else {
                        Label("Format", systemImage: "opticaldisc")
                    }
                }
            }
            Section {
                Button("App Icon", systemImage: "app.badge") { choosingIcon = true }
            }
        } label: {
            Label("Sort and Filter", systemImage: "line.3.horizontal.decrease")
        }
    }

    private func contentButton(_ title: LocalizedStringKey, systemImage: String, _ value: CollectionContent) -> some View {
        Toggle(title, systemImage: systemImage, isOn: Binding { content == value } set: { _ in content = value })
    }

    private func formatButton(_ title: LocalizedStringResource, systemImage: String, _ value: String) -> some View {
        Toggle(isOn: Binding { formatFilter == value } set: { _ in formatFilter = value }) {
            Label(title, systemImage: systemImage)
        }
    }

    private func favoriteRow(_ found: FoundTrack) -> some View {
        let remove = { withAnimation { CollectionHistory.shared.toggleLike(at: found.id.index, of: found.album) } }
        return RowLink(value: .album(AlbumPage(found.album, from: found.id))) {
            FavoriteTrackRow(found: found, zoomNamespace: zoom, onRemove: remove)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 10, leading: 24, bottom: 10, trailing: 28))
        .swipeActions { Button("Remove", systemImage: "heart.slash", action: remove).tint(.red) }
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
        Button("Add to a Collection", systemImage: "plus.square.on.square") { addingToCollection = album }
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
            if showsFavorites, formatFilter == "all" || FoundTrack.liked(in: albums).isEmpty {
                ContentUnavailableView {
                    Label("No Favorite Tracks", systemImage: "heart")
                } description: {
                    Text("Tap the heart of a track in an album to find it here.")
                }
            } else if formatFilter != "all" {
                ContentUnavailableView {
                    Label(showsFavorites ? "No Favorite Tracks" : "No Matching Records", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text(showsFavorites
                        ? "Change the format filter to see your other favorite tracks."
                        : "Change the format filter to see the rest of your collection.")
                }
            } else {
                ContentUnavailableView {
                    Label("No Records Yet", systemImage: albumsSymbol)
                } description: {
                    Text("Scan the barcode of a vinyl or a CD to add it to your collection.")
                } actions: {
                    if let onScan {
                        Button("Scan a Barcode", systemImage: "barcode.viewfinder", action: onScan)
                            .glassButton(prominent: true)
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
