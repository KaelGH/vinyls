import SwiftData
import SwiftUI

@main
struct VinylsApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: [Album.self, AlbumCollection.self])
    }
}

enum AppTab: Hashable {
    case albums, collections, search
}

/// Native iOS 26 tab bar: two destinations (Albums, Collections) plus the detached search button in
/// the bottom bar, as in Photos. Search is not a separate screen: it shows the list of albums filtered
/// live, followed by MusicBrainz records to add, opens the keyboard right away with the field just above
/// it, and Cancel brings back the tab the user came from. The barcode scanner opens from there.
struct RootView: View {
    @State private var selection: AppTab = .albums
    @State private var lastDestination: AppTab = .albums
    @State private var isScanning = ProcessInfo.processInfo.arguments.contains("-lookup")
    @State private var searchText = ""
    @State private var searchTokens: [SearchToken] = []
    @State private var isSearching = false
    /// Pages open in each tab.
    @State private var albumsPath: [LibraryPage] = []
    @State private var collectionsPath: [LibraryPage] = []
    @State private var searchPath: [LibraryPage] = []
    /// Album just added, that the collection is about to show and open.
    @State private var addedAlbum: Album?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.undoManager) private var undoManager

    /// Search the menu was closed for (a pick or Return): it comes back as soon as the user types,
    /// or edits the field again.
    @State private var menuClosedFor: SearchScope?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// While the keyboard is up, the bottom safe area stops at its top edge, under the search
    /// field floating above it: the list needs this much more room so its last row isn't hidden.
    @ScaledMetric(relativeTo: .body) private var searchFieldClearance: CGFloat = 76
    @State private var isKeyboardVisible = false

    private var searchScope: SearchScope { SearchScope(text: searchText, tokens: searchTokens) }

    /// Photos-style menu above the search field, once something is typed.
    private var tokenMenu: some View {
        let isVisible = isSearching && !searchScope.query.isEmpty && menuClosedFor != searchScope
        // Only the menu's appearance is animated, not the field (see `pick`).
        return ZStack(alignment: .bottom) {
            // Keeps the last rows clear of the floating field when the menu isn't there to do it.
            if isKeyboardVisible, isSearchFieldAtBottom {
                Color.clear.frame(height: searchFieldClearance)
            }
            // On iOS 18 nothing fits beside the field, and its bar hides while searching.
            if !isSearchFieldAtBottom, isSearching, searchText.isEmpty, searchTokens.isEmpty {
                Button { isScanning = true } label: {
                    Label("Scan a Barcode", systemImage: "barcode.viewfinder")
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .glassPanel(cornerRadius: 24)
                }
                .padding(.bottom, BarTouchGuard.bottomMargin)
            }
            if isVisible {
                SearchTokenMenu(query: searchText, tokens: searchTokens) { pick($0) }
                    // Like system menus, it stops growing at the first accessibility size so its
                    // four rows still fit above the keyboard on a small iPhone.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .transition(.opacity)
            }
        }
        // It goes at once: only its coming is animated.
        .animation(isVisible ? .snappy(duration: 0.2) : nil, value: isVisible)
    }

    /// Field changes are not animated: the search field lays its text out after the tokens, and
    /// changing both at once (or inside an animation) left the text under the token on device.
    private func pick(_ suggestion: SearchSuggestion) {
        switch suggestion {
        case .collection(let completion):
            // Search the collection for that artist / album (the full name is enough to match it,
            // so one token keeps the field readable); a Vinyl or CD token stays.
            let tokens = searchTokens.filter { $0.format != nil } + [.collection]
            menuClosedFor = SearchScope(text: completion.text, tokens: tokens)
            searchTokens = tokens
            Task { @MainActor in searchText = completion.text }
        case .scoped(let token):
            searchTokens.append(token)
            menuClosedFor = searchScope
        }
    }

    /// From a barcode with no match: open the search tab with its field already focused.
    private func openSearch() {
        isScanning = false
        selection = .search
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            isSearching = true
        }
    }

    /// Whatever the way it was added (scan, search, by hand): back to the collection, which scrolls
    /// to the album and opens it.
    private func show(_ album: Album) {
        isScanning = false
        albumsPath = []
        lastDestination = .albums
        selection = .albums
        isSearching = false
        searchText = ""
        searchTokens = []
        menuClosedFor = nil
        addedAlbum = album
    }

    /// After an undo or redo: leaves the page of a removed album, and goes where the album brought
    /// back or changed can be seen (its page, the search results, else the collection).
    private func follow(_ change: CollectionHistory.Change) {
        switch change.kind {
        case .removed:
            addedAlbum = nil
            albumsPath.removeAll { $0.album?.releaseID == change.releaseID }
            searchPath.removeAll { $0.album?.releaseID == change.releaseID }
            collectionsPath.removeAll { $0.album?.releaseID == change.releaseID }
        case .shown:
            if selection == .search {
                if searchPath.last?.album?.releaseID == change.releaseID { return }
                searchPath = []
                let album = CollectionHistory.album(change.releaseID, in: modelContext)
                if searchScope.isActive, let album,
                   album.matches(searchScope) || !album.tracks(matching: searchScope).isEmpty { return }
                lastDestination = .albums
                isSearching = false
            } else if selection == .collections, collectionsPath.last?.album?.releaseID == change.releaseID {
                return
            }
            selection = .albums
            if albumsPath.last?.album?.releaseID != change.releaseID { albumsPath = [] }
        }
    }

    /// Same for a collection: closes it once removed, else goes where it can be seen.
    private func follow(_ change: CollectionHistory.CollectionChange) {
        let page = LibraryPage.collection(change.collectionID)
        switch change.kind {
        case .removed:
            albumsPath.closeCollection(change.collectionID)
            collectionsPath.closeCollection(change.collectionID)
            searchPath.closeCollection(change.collectionID)
        case .shown:
            if selection == .albums, albumsPath.contains(page) { return }
            if selection == .search, searchPath.contains(page) { return }
            if !collectionsPath.contains(page) { collectionsPath = [] }
            lastDestination = .collections
            isSearching = false
            selection = .collections
        case .membership:
            break // made from the album as well as from the collection: stays there
        }
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Albums", systemImage: albumsSymbol + ".fill", value: .albums) {
                NavigationStack(path: $albumsPath) {
                    CollectionView(onScan: { isScanning = true }, revealing: addedAlbum) { album in
                        addedAlbum = nil
                        albumsPath = [.album(AlbumPage(album))]
                    }
                        .containerBackground(Color.appBackground, for: .navigation)
                        .ignoresTapsBehindBars()
                }
                .environment(\.openCollection) { albumsPath.openCollection($0) }
            }

            Tab("Collections", systemImage: "square.grid.2x2.fill", value: .collections) {
                NavigationStack(path: $collectionsPath) {
                    CollectionsView()
                        .containerBackground(Color.appBackground, for: .navigation)
                        .ignoresTapsBehindBars()
                }
                .environment(\.openCollection) { collectionsPath.openCollection($0) }
            }

            Tab(value: .search, role: .search) {
                NavigationStack(path: $searchPath) {
                    CollectionView(search: searchScope, isSearchTab: true, onScan: { isScanning = true }, onAdded: show) { searchPath = [.album($0)] }
                        .containerBackground(Color.appBackground, for: .navigation)
                        .safeAreaInset(edge: .bottom) { tokenMenu }
                        // As in Photos: the blur would jump ahead of the bar, which moves with the keyboard.
                        .withoutBottomScrollEdge()
                        // After the menu's inset, so the rows beside the menu keep working.
                        .ignoresTapsBehindBars(bottomClearance: isKeyboardVisible && isSearchFieldAtBottom ? searchFieldClearance : BarTouchGuard.bottomMargin)
                }
                .environment(\.openCollection) { searchPath.openCollection($0) }
                // Search context (Albums, Vinyl, CD, Artist) shown as tokens at the start of the
                // field, picked from `tokenMenu` above it.
                .searchable(
                    text: $searchText,
                    tokens: $searchTokens,
                    isPresented: $isSearching,
                    prompt: "Albums, artists…"
                ) { token in
                    Label(token.label, systemImage: token.systemImage)
                }
                .onSubmit(of: .search) { menuClosedFor = searchScope }
                // As in Messages: swiping down from the field lowers the keyboard.
                .keyboardSwipeDownDismiss()
                .searchBarcode(isSearching: isSearching, isEmpty: searchText.isEmpty && searchTokens.isEmpty, isCovered: !searchPath.isEmpty) { isScanning = true }
                .onChange(of: searchTokens) { SearchTokenFont.match() }
                .onChange(of: dynamicTypeSize) { SearchTokenFont.match() }
            }
        }
        // Mockups' "Backgrounds/Secondary" token (#1C1C1E in dark mode) as the app background, at the
        // root: the navigation containers use it instead of their default black, and it is what shows
        // through the translucent keyboard and bars (under the keyboard too).
        .background(Color.appBackground, ignoresSafeAreaEdges: .all)
        .searchTabBar()
        .undoResponder()
        .fullScreenCover(isPresented: $isScanning) {
            ScanView(onSearch: openSearch, onImported: show)
        }
        .onChange(of: undoManager, initial: true) { _, manager in
            CollectionHistory.shared.undoManager = manager
        }
        .onChange(of: CollectionHistory.shared.lastChange) { _, change in
            if let change { follow(change) }
        }
        .onChange(of: CollectionHistory.shared.lastCollectionChange) { _, change in
            if let change { follow(change) }
        }
        .onChange(of: selection) { _, tab in
            if tab != .search { lastDestination = tab } else if !isSearchFieldAtBottom { isSearching = true }
        }
        .onChange(of: isSearching) { _, searching in
            // Cancel: leave search and return where the user was.
            if !searching, selection == .search {
                searchText = ""
                searchTokens = []
                menuClosedFor = nil
                selection = lastDestination
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            // Sent again when a keyboard already up changes: only its return brings the menu back.
            if !isKeyboardVisible {
                menuClosedFor = nil
            }
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
            // However the keyboard went (Return, a swipe on the field, scrolling), the menu goes
            // with it, and comes back with it, or as soon as the user types.
            if isSearching { menuClosedFor = searchScope }
        }
        .task {
            #if DEBUG
            await DemoData.importIfRequested(into: modelContext)
            #endif
            // Albums added offline get their cover, and albums imported before real labels existed
            // get them, once, in the background.
            await AlbumImporter.enrichMissingCovers(in: modelContext)
            await AlbumImporter.enrichMissingMediumPhotos(in: modelContext)
        }
        // The search looks into the tracks, also those of albums never opened.
        .task { await AlbumImporter.enrichMissingTracks(in: modelContext) }
    }
}

extension Color {
    /// App background. Light: the mockups' "Backgrounds/Secondary" token (system gray).
    /// Dark: #121214, deeper than the system gray.
    static let appBackground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x12 / 255, green: 0x12 / 255, blue: 0x14 / 255, alpha: 1)
            : .secondarySystemBackground
    })
}
