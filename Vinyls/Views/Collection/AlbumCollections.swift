import SwiftData
import SwiftUI

extension EnvironmentValues {
    /// Opens a collection (its `collectionID`) in the current tab.
    @Entry var openCollection: (String) -> Void = { _ in }
}

/// Collections an album is in, as small covers at the end of its page; nothing when it is in none.
struct AlbumCollections: View {
    let album: Album

    @Query(sort: \AlbumCollection.createdAt) private var collections: [AlbumCollection]
    @Query private var albums: [Album]
    @Environment(\.openCollection) private var openCollection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let releaseID = album.releaseID
        let found = collections.filter { $0.releaseIDs.contains(releaseID) }
        if !found.isEmpty {
            let columns = dynamicTypeSize.isAccessibilitySize ? 2 : 3
            VStack(alignment: .leading, spacing: 12) {
                Text("In Your Collections")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: columns),
                    spacing: 16
                ) {
                    ForEach(found) { collection in
                        Button { openCollection(collection.collectionID) } label: { card(collection) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    private func card(_ collection: AlbumCollection) -> some View {
        let members = collection.albums(in: albums)
        return VStack(alignment: .leading, spacing: 1) {
            CollectionCover(photo: collection.coverData, albums: members, cornerRadius: 8)
                .padding(.bottom, 5)
            Text(collection.name).font(.footnote)
            Text("^[\(members.count) album](inflect: true)").font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
