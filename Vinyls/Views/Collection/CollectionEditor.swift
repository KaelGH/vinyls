import PhotosUI
import SwiftData
import SwiftUI

/// Sheet to create a collection or change it: cover, name and albums. Like `DiscEditor`, it edits a
/// draft, saved on confirm.
struct CollectionEditor: View {
    private let original: CollectionCopy
    private let isNew: Bool
    private let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var albums: [Album]
    @State private var draft: CollectionCopy
    @State private var photoItem: PhotosPickerItem?
    @State private var camera: PhotoFrame?
    @State private var confirmingDiscard = false
    @FocusState private var isNaming: Bool

    /// - Parameter album: already picked in a new collection.
    init(collection: AlbumCollection? = nil, album: Album? = nil, onSaved: @escaping () -> Void = {}) {
        let copy = collection.map(CollectionCopy.init) ?? CollectionCopy(releaseIDs: album.map { [$0.releaseID] } ?? [])
        original = copy
        isNew = collection == nil
        self.onSaved = onSaved
        _draft = State(initialValue: copy)
    }

    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var pickedAlbums: [Album] {
        let byID = Dictionary(albums.map { ($0.releaseID, $0) }, uniquingKeysWith: { first, _ in first })
        return draft.releaseIDs.compactMap { byID[$0] }
    }

    private var sortedAlbums: [Album] {
        albums.sorted {
            let order = $0.artistSortName.localizedStandardCompare($1.artistSortName)
            return order == .orderedSame ? ($0.year ?? 0) < ($1.year ?? 0) : order == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CollectionCover(photo: draft.coverData, albums: pickedAlbums, cornerRadius: 14)
                        .frame(width: 160)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    TextField("Collection Name", text: $draft.name)
                        .focused($isNaming)
                        .submitLabel(.done)
                }
                Section {
                    if GuidedCamera.isAvailable {
                        Button("Take a Photo", systemImage: "camera") { camera = .cover }
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Choose an Image", systemImage: "photo")
                    }
                    if draft.coverData != nil {
                        Button("Use the Album Covers", systemImage: "arrow.counterclockwise") {
                            withAnimation { draft.coverData = nil }
                        }
                    }
                }
                if !albums.isEmpty {
                    Section("Albums") {
                        ForEach(sortedAlbums) { albumRow($0) }
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .task(id: photoItem) {
                guard let photoItem, let data = try? await photoItem.loadTransferable(type: Data.self),
                      let photo = await AlbumImporter.downsample(data, maxPixelSize: 600, square: true) else { return }
                // Cleared, so picking the same photo again still loads it.
                self.photoItem = nil
                withAnimation { draft.coverData = photo }
            }
            .fullScreenCover(item: $camera) { frame in
                GuidedCamera(frame: frame) { data in
                    withAnimation { draft.coverData = data }
                }
            }
            .navigationTitle(isNew ? "New Collection" : "Edit Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        if draft != original { confirmingDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard Changes?", isPresented: $confirmingDiscard) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        draft.name = name
                        CollectionHistory.shared.save(draft, in: modelContext)
                        dismiss()
                        onSaved()
                    }
                    .glassButton(prominent: true)
                    .disabled(name.isEmpty)
                }
            }
        }
        .interactiveDismissDisabled(draft != original)
        .onAppear { if isNew { isNaming = true } }
    }

    private func albumRow(_ album: Album) -> some View {
        let isPicked = draft.releaseIDs.contains(album.releaseID)
        return Button {
            withAnimation {
                if isPicked { draft.releaseIDs.removeAll { $0 == album.releaseID } } else { draft.releaseIDs.append(album.releaseID) }
            }
        } label: {
            HStack {
                CompactAlbumRow(album: album)
                SelectionMark(isSelected: isPicked)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// Sheet to choose the collections an album is in, or create one with it.
struct AddToCollectionSheet: View {
    let album: Album

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \AlbumCollection.createdAt) private var collections: [AlbumCollection]
    @Query private var albums: [Album]
    /// Collections whose circle was tapped, saved on confirm.
    @State private var changed: Set<String> = []
    @State private var isCreating = false

    var body: some View {
        NavigationStack {
            List {
                Section { CompactAlbumRow(album: album) }
                Section {
                    Button("New Collection", systemImage: "plus") { isCreating = true }
                    ForEach(collections) { row($0) }
                }
            }
            .navigationTitle("Add to a Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { save() }
                        .glassButton(prominent: true)
                }
            }
            .sheet(isPresented: $isCreating) {
                CollectionEditor(album: album) { save() }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func isMember(_ collection: AlbumCollection) -> Bool {
        collection.releaseIDs.contains(album.releaseID) != changed.contains(collection.collectionID)
    }

    private func save() {
        for collection in collections where changed.contains(collection.collectionID) {
            CollectionHistory.shared.setMembership(of: album, in: collection, to: isMember(collection))
        }
        dismiss()
    }

    private func row(_ collection: AlbumCollection) -> some View {
        let members = collection.albums(in: albums)
        return Button {
            changed.formSymmetricDifference([collection.collectionID])
        } label: {
            HStack(spacing: 12) {
                CollectionCover(photo: collection.coverData, albums: members, cornerRadius: 6)
                    .frame(width: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(collection.name).lineLimit(1)
                    Text("^[\(members.count) album](inflect: true)").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SelectionMark(isSelected: isMember(collection))
            }
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isMember(collection) ? .isSelected : [])
    }
}
