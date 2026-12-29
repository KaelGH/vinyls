import SwiftData
import SwiftUI

/// An album of the collection: the artwork at the top, its discs rolled out of the sleeve,
/// then title, artist, year and the track list (fetched once from MusicBrainz, then kept).
struct AlbumDetailView: View {
    let album: Album

    /// `startsAsInList`: opened from a list where the discs roll with the scroll; else they were out.
    init(album: Album, startsAsInList: Bool = true) {
        self.album = album
        _startRollIn = State(initialValue: startsAsInList ? AlbumArtwork.listRollIn[album.persistentModelID] ?? 0 : 0)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 375
    @State private var isRolledOut = false
    /// How far the discs were rolled into the sleeve in the list: the zoom starts from there.
    @State private var startRollIn: CGFloat
    @State private var tilt = DeviceTilt()
    @State private var showsInfo = false
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var editing = false
    @State private var addingToCollection = false

    /// How far the discs roll out of the sleeve once the view is open, in cover sides…
    private static let rollOut: CGFloat = 0.25
    /// …plus or minus this much as the phone is tilted to the right / left.
    private static let tiltRoll: CGFloat = 0.09

    /// Width of the rolled-out artwork for a cover side of 1.
    private var artworkRatio: CGFloat {
        1.5 + AlbumArtwork.rollOutWidth(discsOut: Self.rollOut + Self.tiltRoll, discCount: album.discs.count, side: 1)
    }

    private var side: CGFloat {
        min((width - 48) / artworkRatio, 260)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                artwork

                Group {
                    info
                    tracks
                    AlbumCollections(album: album)
                }
                .opacity(showsInfo ? 1 : 0)
                .offset(y: showsInfo ? 0 : 16)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        // Rounded: the zoom measures 375.0000000000001 for 375, and the artwork sized from it would
        // change the measure again, endlessly.
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .containerBackground(Color.appBackground, for: .navigation)
        // Not shown, but listed by a long press on the back button of the next pages.
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Edit Discs", systemImage: "paintpalette") { editing = true }
                    Button("Add to a Collection", systemImage: "plus.square.on.square") { addingToCollection = true }
                }
            }
        }
        .sheet(isPresented: $editing) { DiscEditor(album: album) }
        .sheet(isPresented: $addingToCollection) { AddToCollectionSheet(album: album) }
        .onAppear(perform: appear)
        .onDisappear { tilt.stop() }
        .onChange(of: reduceMotion) { _, reduce in reduce ? tilt.stop() : tilt.start() }
        .task { await loadTracksIfNeeded() }
    }

    // MARK: Artwork

    private var artwork: some View {
        DetailArtwork(
            cover: CoverCache.image(for: album),
            isLoadingCover: CoverLoading.shared.contains(album),
            labels: CoverCache.labels(for: album),
            format: album.format,
            discs: album.discs,
            labelStyle: album.labelStyle,
            blankLabelColor: album.blankLabelColor,
            side: side,
            discsOut: isRolledOut ? Self.rollOut : 0,
            rollIn: isRolledOut ? 0 : startRollIn,
            tiltRoll: isRolledOut ? Self.tiltRoll : 0,
            tilt: tilt
        )
        // Room for the rolled-out discs from the start: the sleeve doesn't move.
        .frame(width: side * artworkRatio, alignment: .leading)
        // Decorative drawing, but what it shows (disc count and edition) is spoken.
        .accessibilityElement()
        .accessibilityLabel(Text(album.discsDescription))
        .accessibilityAddTraits(.isImage)
    }

    // MARK: Header

    private var info: some View {
        VStack(spacing: 4) {
            Text(album.title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(album.artist)
                .font(.title3)
                .foregroundStyle(.tint)
            Text(details)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            RatingControl(rating: album.rating) { rating in
                CollectionHistory.shared.rate(album, rating)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    /// "Vinyl · 2015"
    private var details: String {
        var parts = [String(localized: album.format.label)]
        if let year = album.year { parts.append(String(year)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Tracks

    @ViewBuilder
    private var tracks: some View {
        if let tracks = album.tracks, !tracks.isEmpty {
            TrackList(tracks: tracks) { index in
                CollectionHistory.shared.toggleLike(at: index, of: album)
            }
        } else if isLoading {
            ProgressView().padding(.top, 16)
        } else if let loadError {
            VStack(spacing: 8) {
                Text(loadError)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Try Again") { Task { await loadTracks() } }
            }
            .padding(.top, 16)
        } else if album.tracks != nil, !album.isManual {
            Text("No track list for this release.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 16)
        }
    }

    private func loadTracksIfNeeded() async {
        guard album.tracks == nil, !album.isManual else { return }
        await loadTracks()
    }

    private func loadTracks() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let tracks = try await ReleaseSearch.tracks(for: album)
            withAnimation { album.tracks = tracks }
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Animation

    /// While the zoom transition grows the artwork into place, the discs roll a bit further out of
    /// the sleeve, then the text fades in below.
    private func appear() {
        if !reduceMotion { tilt.start() }
        guard !isRolledOut else { return }
        if reduceMotion {
            isRolledOut = true
            showsInfo = true
            return
        }
        withAnimation(.smooth(duration: 0.9).delay(0.1)) { isRolledOut = true }
        withAnimation(.easeOut(duration: 0.35).delay(0.3)) { showsInfo = true }
    }
}

/// The artwork of the detail view, apart so the phone's tilt (30 updates a second) only redraws it.
/// It gets the decoded images rather than the album, so those updates don't touch the store.
private struct DetailArtwork: View {
    let cover: UIImage?
    let isLoadingCover: Bool
    let labels: [UIImage]
    let format: MediaFormat
    let discs: [Disc]
    let labelStyle: LabelStyle
    let blankLabelColor: RGBColor?
    let side: CGFloat
    let discsOut: CGFloat
    let rollIn: CGFloat
    let tiltRoll: CGFloat
    let tilt: DeviceTilt

    var body: some View {
        AlbumArtwork(
            cover: cover,
            isLoadingCover: isLoadingCover,
            format: format,
            discs: discs,
            labels: labels,
            labelStyle: labelStyle,
            blankLabelColor: blankLabelColor,
            side: side,
            discsOut: discsOut + tiltRoll * CGFloat(tilt.value),
            rollIn: rollIn
        )
    }
}

/// Tracks grouped by disc ("Disc 2" headers only for multi-disc releases), with a heart to like each one and the total duration.
private struct TrackList: View {
    let tracks: [Track]
    /// Gets the position of the track in `tracks`.
    let onToggleLike: (Int) -> Void

    @ScaledMetric(relativeTo: .body) private var numberWidth: CGFloat = 28

    var body: some View {
        let discs = Dictionary(grouping: Array(tracks.enumerated()), by: \.element.disc).sorted { $0.key < $1.key }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(discs, id: \.key) { disc, tracks in
                if discs.count > 1 {
                    Text("Disc \(disc)")
                        .font(.headline)
                        .padding(.top, disc == discs.first?.key ? 0 : 20)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(tracks, id: \.offset) { index, track in
                    row(track, at: index)
                    if index != tracks.last?.offset {
                        Divider().padding(.leading, numberWidth + 12)
                    }
                }
            }
            summary
                .padding(.top, 16)
        }
    }

    private func row(_ track: Track, at index: Int) -> some View {
        let isLiked = track.isLiked == true
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(track.number)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: numberWidth, alignment: .leading)
            Text(track.title)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let duration = track.duration {
                Text(duration, format: .time(pattern: .minuteSecond))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            // Not a button, which fades its label from one heart to the other.
            Group {
                if isLiked { Image(systemName: "heart.fill") } else { Image(systemName: "heart") }
            }
            .animation(nil, value: isLiked)
            .foregroundStyle(.secondary)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .onTapGesture { onToggleLike(index) }
            // 44 pt to touch, without making the row taller or moving the heart off the margin.
            .padding(.vertical, -11)
            .padding(.horizontal, -11)
            .accessibilityHidden(true)
        }
        .font(.body)
        .padding(.vertical, 11)
        .sensoryFeedback(.selection, trigger: isLiked)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isLiked ? Text("Favorite") : Text(verbatim: ""))
        .accessibilityAction(named: isLiked ? Text("Remove from Favorites") : Text("Add to Favorites")) { onToggleLike(index) }
    }

    /// "12 tracks, 45 minutes"
    private var summary: some View {
        let total = tracks.compactMap(\.length).reduce(0, +)
        let minutes = Duration.milliseconds(total)
            .formatted(.units(allowed: [.hours, .minutes], width: .wide))
        return Text(total > 0 ? "^[\(tracks.count) track](inflect: true), \(minutes)" : "^[\(tracks.count) track](inflect: true)")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}
