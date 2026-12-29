import SwiftData
import SwiftUI

/// The "Collections" tab: a grid of covers. Also builds the pages opened from it.
struct CollectionsView: View {
    @Query(sort: \AlbumCollection.createdAt) private var collections: [AlbumCollection]
    @Query private var albums: [Album]
    @State private var isCreating = false
    @State private var editing: AlbumCollection?
    @Namespace private var zoom
    /// Row of the last album opened in a collection (see `CollectionView`).
    @State private var openSource: AnyHashable?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 24) {
                ForEach(collections) { collection in
                    NavigationLink(value: LibraryPage.collection(collection.collectionID)) {
                        card(collection)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Edit Collection", systemImage: "pencil") { editing = collection }
                        Button("Delete Collection", systemImage: "trash", role: .destructive) {
                            CollectionHistory.shared.delete(collection)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, BarTouchGuard.bottomMargin)
        }
        .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        .overlay {
            if collections.isEmpty {
                ContentUnavailableView {
                    Label("No Collections Yet", systemImage: "square.grid.2x2")
                } description: {
                    Text("Group albums the way you like: by mood, by shelf, by genre…")
                } actions: {
                    Button("New Collection", systemImage: "plus") { isCreating = true }
                        .buttonStyle(.glassProminent)
                }
            }
        }
        // Same title as the albums.
        .navigationTitle("Collections")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Text("Collections")
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                Button("New Collection", systemImage: "plus") { isCreating = true }
            }
        }
        .navigationDestination(for: LibraryPage.self) { page in
            switch page {
            case .collection(let id): CollectionPage(collectionID: id, zoom: zoom, openSource: openSource)
            case .album(let page):
                AlbumDetailView(album: page.album)
                    .navigationTransition(.zoom(sourceID: page.zoomSource, in: zoom))
                    .onAppear { openSource = page.zoomSource }
            }
        }
        .sheet(isPresented: $isCreating) { CollectionEditor() }
        .sheet(item: $editing) { CollectionEditor(collection: $0) }
    }

    private func card(_ collection: AlbumCollection) -> some View {
        let members = collection.albums(in: albums)
        return VStack(alignment: .leading, spacing: 2) {
            CollectionCover(photo: collection.coverData, albums: members)
                .padding(.bottom, 6)
            Text(collection.name).font(.body).lineLimit(1)
            Text("^[\(members.count) album](inflect: true)").font(.subheadline).foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// An open collection: its name, then its albums as in the list of all of them.
struct CollectionPage: View {
    let zoom: Namespace.ID
    let openSource: AnyHashable?

    @Query private var found: [AlbumCollection]
    @Query private var albums: [Album]
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var editingAlbum: Album?
    @State private var addingToCollection: Album?
    @State private var zoomPhase = ZoomPhase.closed

    init(collectionID: String, zoom: Namespace.ID, openSource: AnyHashable?) {
        self.zoom = zoom
        self.openSource = openSource
        _found = Query(filter: #Predicate { $0.collectionID == collectionID })
    }

    var body: some View {
        Group {
            if let collection = found.first { list(collection) }
        }
        .containerBackground(Color.appBackground, for: .navigation)
        .ignoresTapsBehindBars()
        .navigationBarTitleDisplayMode(.inline)
    }

    private func list(_ collection: AlbumCollection) -> some View {
        let members = collection.albums(in: albums)
        return List {
            VStack(alignment: .leading, spacing: 2) {
                Text(collection.name)
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("^[\(members.count) album](inflect: true)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 24, bottom: 20, trailing: 24))
            ForEach(members) { album in
                NavigationLink(value: LibraryPage.album(AlbumPage(album, in: collection.collectionID))) {
                    AlbumRow(album: album, zoomNamespace: zoom, collectionID: collection.collectionID)
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                // Same as in `CollectionView`.
                .listRowInsets(EdgeInsets(top: 4, leading: 24, bottom: 28, trailing: 28))
                .swipeActions { removeButton(album, from: collection) }
                .contextMenu {
                    Button("Edit Discs", systemImage: "paintpalette") { editingAlbum = album }
                    Button("Add to a Collection", systemImage: "plus.square.on.square") { addingToCollection = album }
                    removeButton(album, from: collection)
                }
            }
        }
        .listStyle(.plain)
        .contentMargins(.bottom, BarTouchGuard.bottomMargin, for: .scrollContent)
        .scrollTicks(enabled: true)
        .discsRollViewport()
        .scrollContentBackground(.hidden)
        .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        .overlay {
            if members.isEmpty {
                ContentUnavailableView {
                    Label("Empty Collection", systemImage: "music.note.square.stack")
                } description: {
                    Text("Add albums from here, or touch and hold one in your list of albums.")
                } actions: {
                    Button("Add Albums", systemImage: "plus") { isEditing = true }
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .navigationTitle(collection.name)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Edit Collection", systemImage: "pencil") { isEditing = true }
                    // No confirmation: the albums stay, and shaking the iPhone undoes it.
                    Button("Delete Collection", systemImage: "trash", role: .destructive) {
                        dismiss()
                        CollectionHistory.shared.delete(collection)
                    }
                }
            }
        }
        .flatZoomTransition { zoomPhase = $0 }
        .environment(\.openZoomSource, openSource)
        .environment(\.zoomPhase, zoomPhase)
        .sheet(isPresented: $isEditing) { CollectionEditor(collection: collection) }
        .sheet(item: $editingAlbum) { DiscEditor(album: $0) }
        .sheet(item: $addingToCollection) { AddToCollectionSheet(album: $0) }
    }

    private func removeButton(_ album: Album, from collection: AlbumCollection) -> some View {
        Button("Remove from Collection", systemImage: "minus.circle", role: .destructive) {
            CollectionHistory.shared.setMembership(of: album, in: collection, to: false)
        }
    }
}
