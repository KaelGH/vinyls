import SwiftUI

/// Square cover of a collection: the photo chosen by the user, else its first four sleeves: one
/// fills the square, two share it, and with three the first takes a half.
struct CollectionCover: View {
    let photo: Data?
    let albums: [Album]
    var cornerRadius: CGFloat = 10

    init(photo: Data?, albums: [Album], cornerRadius: CGFloat = 10) {
        self.photo = photo
        self.albums = albums
        self.cornerRadius = cornerRadius
    }

    var body: some View {
        Group {
            if let photo = CoverCache.image(photo) {
                tile(photo)
            } else if albums.isEmpty {
                Color(.tertiarySystemFill).overlay {
                    Image(systemName: "square.grid.2x2").font(.title2).foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        sleeve(0)
                        if albums.count >= 4 { sleeve(2) }
                    }
                    if albums.count >= 2 {
                        VStack(spacing: 0) {
                            sleeve(1)
                            if albums.count >= 3 { sleeve(albums.count == 3 ? 2 : 3) }
                        }
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .background(Color(.tertiarySystemFill))
        .clipShape(.rect(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func sleeve(_ index: Int) -> some View {
        if let cover = CoverCache.image(for: albums[index]) {
            tile(cover)
        } else {
            Color(.tertiarySystemFill).overlay {
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
        }
    }

    private func tile(_ image: UIImage) -> some View {
        Color.clear
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipped()
    }
}

/// Small sleeve, title and artist, to pick an album or recall which one is concerned.
struct CompactAlbumRow: View {
    let album: Album

    var body: some View {
        HStack(spacing: 12) {
            CollectionCover(photo: nil, albums: [album], cornerRadius: 6)
                .frame(width: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).foregroundStyle(.primary)
                Text(album.artist).font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Round checkmark of the rows that can be picked.
struct SelectionMark: View {
    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            .accessibilityHidden(true)
    }
}
