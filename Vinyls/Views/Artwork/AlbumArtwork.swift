import ImageIO
import SwiftData
import SwiftUI
import UIKit

/// Figma "Album image": the cover with the discs sliding out on its right.
/// The number of visible discs follows the number of physical discs (up to 6),
/// with the same spacing as the "Vinyl list" variants (8 / 7 / 6 pt per extra disc).
struct AlbumArtwork: View {
    let cover: UIImage?
    /// The cover is being looked for: a shimmer instead of the "no cover" symbol.
    var isLoadingCover = false
    let format: MediaFormat
    let discs: [Disc]
    /// Real label photos, one per disc (may be empty).
    var labels: [UIImage] = []
    var labelStyle: LabelStyle = .real
    /// Color of the blank label; `nil` follows each disc's color.
    var blankLabelColor: RGBColor? = nil
    /// Side of the square cover; the artwork is 1.5× wider.
    var side: CGFloat = 100
    /// How much further the discs are pulled out of the sleeve, as a fraction of `side`. They roll
    /// as they slide (rotation = distance / radius), so it can be animated like a record rolling out.
    var discsOut: CGFloat = 0
    /// In a scrolling list: the discs roll back into the sleeve near the top and bottom edges of
    /// the list, and out (to `discsOut`) as they get to its vertical center. The list sets
    /// `rollViewport` with `discsRollViewport()`.
    var rollsWithScroll = false
    /// How far the discs are rolled back into the sleeve, from 0 (out) to 1 (in), as in a list
    /// near its edges: the detail view starts from the list's state.
    var rollIn: CGFloat = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rollViewport) private var viewport

    static let maxVisibleDiscs = 6
    /// While rolling out, each disc further back travels this much more than the one in front of it
    /// (fraction of `discsOut`), so a multi-disc set spreads apart.
    static let rollSeparation: CGFloat = 0.45
    /// Angle of the discs at rest (fully out in the list): the label is turned slightly
    /// counterclockwise, so that it ends up less turned once rolled out in the detail view.
    static let restAngle = Angle.degrees(-12)
    /// How far the front disc rolls back into the sleeve at the edges of a list, as a fraction of
    /// `side`; the discs behind it roll further (`rollSeparation`), like a fan closing.
    static let rollInDistance: CGFloat = 0.26

    /// How far the discs are rolled in (0 out, 1 in) for an artwork centered at `midY` (global).
    nonisolated static func scrollRollIn(midY: CGFloat, viewport: RollViewport) -> CGFloat {
        let frame = viewport.frame
        guard frame.height > 0 else { return 0 }
        let focus = frame.minY + viewport.focus
        // Normalized by the room between the focus line and the edge on that side, plus a margin:
        // the discs are fully in only off screen (the list also shows under the bars), so the
        // motion never visibly stops at the edges.
        let room = (midY < focus ? focus - frame.minY : frame.maxY - focus) + RollViewport.overscan
        let distance = min(abs(midY - focus) / max(room, 1), 1)
        return viewport.strength * distance * distance
    }

    /// How far each album's discs were rolled in when the list last laid it out (not observed: it
    /// changes on every scroll frame and is only read when an album opens).
    static var listRollIn: [PersistentIdentifier: CGFloat] = [:]

    /// Distance the disc at `index` rolls back to be fully in: the more so the further back,
    /// but never past the left edge of the sleeve.
    private func rollInDistance(_ index: Int, count: Int, step: CGFloat, diameter: CGFloat) -> CGFloat {
        let wanted = Self.rollInDistance * side * (1 + Self.rollSeparation * CGFloat(index))
        let room = side * 1.5 - diameter - CGFloat(count - 1 - index) * step
        return max(0, min(wanted, room))
    }

    /// Extra width taken by the rolled-out discs, beyond the 1.5 × `side` of the artwork at rest.
    static func rollOutWidth(discsOut: CGFloat, discCount: Int, side: CGFloat) -> CGFloat {
        let count = min(max(discCount, 1), maxVisibleDiscs)
        return discsOut * side * (1 + rollSeparation * CGFloat(count - 1))
    }

    /// Distance rolled by the disc at `index` (0 = front, nearest the sleeve).
    private func rollDistance(_ index: Int) -> CGFloat {
        discsOut * side * (1 + Self.rollSeparation * CGFloat(index))
    }

    var body: some View {
        let scale = side / 100
        let visible = Array(discs.prefix(Self.maxVisibleDiscs).enumerated())
        let step = Self.step(for: visible.count) * scale
        let coverLabel = cover.map(Image.init(uiImage:))
        let maxRoll = Self.rollOutWidth(discsOut: discsOut, discCount: visible.count, side: side)
        let width = side * 1.5 + maxRoll
        // A CD (120 mm) is smaller than its jewel case (142 × 125 mm); a vinyl almost fills its sleeve.
        let diameter = (format == .cd ? 84 : 94) * scale
        let radius = diameter / 2
        let scrolls = rollsWithScroll && !reduceMotion
        let viewport = viewport
        let rollIn = rollIn

        ZStack(alignment: .leading) {
            ZStack(alignment: .trailing) {
                ForEach(visible.reversed(), id: \.offset) { index, disc in
                    let back = rollInDistance(index, count: visible.count, step: step, diameter: diameter)
                    let distance = rollDistance(index) - back * rollIn
                    // Rolling without slipping: the angle follows the distance travelled.
                    let disc = discView(
                        disc,
                        label: label(at: index, cover: coverLabel),
                        index: index,
                        diameter: diameter
                    )
                    .rotationEffect(.radians(Double(distance / radius)) + Self.restAngle)
                    // Rolling back into the sleeve while scrolling (computed at render time: no redraw).
                    .visualEffect { content, proxy in
                        content.rotationEffect(.radians(scrolls
                            ? -Double(back * Self.scrollRollIn(midY: proxy.frame(in: .global).midY, viewport: viewport) / radius)
                            : 0))
                    }
                    Group {
                        if format == .vinyl, index > 0, visible[index - 1].element.isTranslucent {
                            // The front disc has rolled less: it sits further left than at rest.
                            let frontBack = rollInDistance(index - 1, count: visible.count, step: step, diameter: diameter)
                            let frontOffset = step + distance - (rollDistance(index - 1) - frontBack * rollIn)
                            seenThroughTranslucentDisc(
                                disc, frontOffset: frontOffset, diameter: diameter, scale: scale,
                                scrollShift: scrolls ? back - frontBack : 0, viewport: viewport
                            )
                        } else {
                            disc
                        }
                    }
                    .offset(x: -CGFloat(visible.count - 1 - index) * step - (maxRoll - distance))
                    .visualEffect { content, proxy in
                        content.offset(x: scrolls
                            ? -back * Self.scrollRollIn(midY: proxy.frame(in: .global).midY, viewport: viewport)
                            : 0)
                    }
                }
            }
            .frame(width: width, height: side, alignment: .trailing)

            Group {
                switch format {
                case .vinyl: CoverView(image: cover, isLoading: isLoadingCover).frame(width: side, height: side)
                case .cd: JewelCase(image: cover, isLoading: isLoadingCover, side: side)
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 1.5, x: 3)
        }
        .frame(width: width, height: side)
        // One silhouette for cover + discs: without it SwiftUI shadows every disc separately,
        // so stacked discs accumulate a darker, wider halo than the cover.
        .compositingGroup()
        // "Art cover Elevation" (5 stacked 7 % shadows) approximated by a single soft shadow.
        .shadow(color: .black.opacity(0.18), radius: 8, y: 6)
    }

    /// A disc behind a translucent one, like the background blur of the mockups: blurred only
    /// where the front disc covers it (front disc = same circle shifted left by `frontOffset`),
    /// sharp on the edge that sticks out.
    /// While scrolling, the front disc rolls in `scrollShift` less than this one when fully in.
    private func seenThroughTranslucentDisc(
        _ disc: some View, frontOffset: CGFloat, diameter: CGFloat, scale: CGFloat,
        scrollShift: CGFloat, viewport: RollViewport
    ) -> some View {
        let front = Circle().frame(width: diameter, height: diameter).offset(x: -frontOffset)
            .visualEffect { content, proxy in
                content.offset(x: scrollShift == 0
                    ? 0
                    : scrollShift * Self.scrollRollIn(midY: proxy.frame(in: .global).midY, viewport: viewport))
            }
        return ZStack {
            disc.mask {
                Rectangle()
                    .overlay { front.blendMode(.destinationOut) }
                    .compositingGroup()
            }
            disc
                .blur(radius: 1.2 * scale)
                .mask { front }
        }
    }

    /// Real (or chosen) label when available (one per disc), else the cover; nothing for a blank sticker.
    private func label(at index: Int, cover: Image?) -> Image? {
        switch labelStyle {
        case .blank: nil
        case .cover: cover
        case .real, .custom: labels.isEmpty ? cover : Image(uiImage: labels[index % labels.count])
        }
    }

    @ViewBuilder
    private func discView(_ disc: Disc, label: Image?, index: Int, diameter: CGFloat) -> some View {
        switch format {
        case .vinyl: VinylDisc(disc: disc, label: label, labelColor: blankLabelColor, variant: index, diameter: diameter)
        case .cd: CompactDisc().frame(width: diameter, height: diameter)
        }
    }

    private static func step(for count: Int) -> CGFloat {
        switch count {
        case ...2: 8
        case 3: 7
        default: 6
        }
    }
}

private struct CoverView: View {
    let image: UIImage?
    let isLoading: Bool

    var body: some View {
        Group {
            if let image {
                // Fills the square it is given, whatever the image's own proportions: scaledToFill
                // alone would overflow it (and the clip below would follow the overflow).
                Color.clear.overlay {
                    Image(uiImage: image).resizable().scaledToFill()
                }
                .transition(.opacity)
            } else {
                Rectangle()
                    .fill(Color(.systemGray5)) // opaque: the discs must stay hidden behind the sleeve
                    .overlay {
                        if isLoading {
                            Shimmer()
                        } else {
                            Image(systemName: "music.note")
                                .font(.title)
                                .foregroundStyle(.secondary)
                        }
                    }
            }
        }
        .animation(.easeOut(duration: 0.3), value: image == nil)
        .clipShape(.rect(cornerRadius: 1))
    }
}

/// Band of light sweeping over a placeholder; with Reduce Motion, a slow pulse instead.
/// Driven by the clock, so the list row and the album page stay in step during the zoom.
private struct Shimmer: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let period = 1.5

    var body: some View {
        let light = Color.white.opacity(colorScheme == .dark ? 0.13 : 0.6)
        TimelineView(.animation(minimumInterval: 1 / 60)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let progress = time.truncatingRemainder(dividingBy: Self.period) / Self.period
            if reduceMotion {
                light.opacity(0.5 + 0.5 * sin(time * 2))
            } else {
                // From fully off the leading corner to fully off the trailing one.
                let start = -1.2 + 2.4 * progress
                LinearGradient(
                    colors: [.clear, light, .clear],
                    startPoint: UnitPoint(x: start, y: start * 0.4),
                    endPoint: UnitPoint(x: start + 1, y: start * 0.4 + 0.4)
                )
            }
        }
    }
}

/// Albums whose cover is being looked for, which may take a while when MusicBrainz is busy.
@Observable
final class CoverLoading {
    static let shared = CoverLoading()

    private var releaseIDs: Set<String> = []

    func start(_ album: Album) { releaseIDs.insert(album.releaseID) }
    func stop(_ releaseID: String) { releaseIDs.remove(releaseID) }
    func contains(_ album: Album) -> Bool { releaseIDs.contains(album.releaseID) }
}

/// A CD's clear plastic jewel case seen from the front, `side` wide: dark tray, ridged hinge on
/// the left, the booklet (cover) under the lid and the glossy lid on top. Real proportions:
/// 142 × 125 mm case, 120 mm booklet.
private struct JewelCase: View {
    let image: UIImage?
    let isLoading: Bool
    let side: CGFloat

    var body: some View {
        let scale = side / 100
        let height = side * 125 / 142
        let cover = side * 120 / 142
        let margin = (height - cover) / 2
        let hinge = side - cover - margin
        let corner = RoundedRectangle(cornerRadius: 1.5 * scale)

        ZStack(alignment: .leading) {
            // Opaque tray: the discs must stay hidden behind the case.
            corner.fill(Color(white: 0.13))
            // Ridges of the hinge.
            HStack(spacing: 1.6 * scale) {
                ForEach(0..<4, id: \.self) { _ in
                    Rectangle().fill(.white.opacity(0.14)).frame(width: 0.5 * scale)
                }
            }
            .padding(.vertical, 2 * scale)
            .padding(.leading, 2.5 * scale)
            CoverView(image: image, isLoading: isLoading)
                .frame(width: cover, height: cover)
                .offset(x: hinge)
            // Edge of the lid along the hinge.
            Rectangle()
                .fill(.white.opacity(0.28))
                .frame(width: 0.5 * scale)
                .offset(x: hinge - 1.2 * scale)
            // Glossy lid.
            corner
                .fill(LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.24), location: 0),
                        .init(color: .white.opacity(0.05), location: 0.42),
                        .init(color: .clear, location: 0.55),
                        .init(color: .white.opacity(0.08), location: 1),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .strokeBorder(.white.opacity(0.3), lineWidth: 0.6 * scale)
        }
        .frame(width: side, height: height)
    }
}

/// Decodes stored images once and keeps them in memory (evicted under pressure).
/// Album images are keyed by release and `Album.artworkVersion`, so a list row or the detail view
/// redrawing doesn't read the image data again; it is only read when the version changes.
enum CoverCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 200
        return cache
    }()

    private static let labelCache: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 200
        return cache
    }()

    /// The cover shown for an album: the one chosen by the user, else the MusicBrainz one.
    static func image(for album: Album) -> UIImage? {
        let key = "\(album.releaseID)#\(album.artworkVersion)#cover" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        // A list may still draw the row of an album just deleted: SwiftData can't load its pictures
        // anymore, and crashes when asked to.
        guard album.modelContext != nil else { return nil }
        guard let image = decode(album.customCoverData ?? album.coverData) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    /// Label images of an album for its label style (or `style`, the editor's draft): the image
    /// chosen by the user, else the real label crops.
    static func labels(for album: Album, style: LabelStyle? = nil) -> [UIImage] {
        let isCustom = (style ?? album.labelStyle) == .custom
        let key = "\(album.releaseID)#\(album.artworkVersion)#labels#\(isCustom)" as NSString
        if let cached = labelCache.object(forKey: key) as? [UIImage] { return cached }
        guard album.modelContext != nil else { return [] } // deleted: same as the cover
        let images = isCustom
            ? decodeLabel(album.customLabelData).map { [$0] } ?? []
            : album.labelPhotos.compactMap(decodeLabel)
        labelCache.setObject(images as NSArray, forKey: key)
        return images
    }

    /// An image not saved yet (the editor's draft), keyed by its own bytes.
    static func image(_ data: Data?) -> UIImage? {
        guard let data else { return nil }
        let key = "draft#\(data.count)#\(data.hashValue)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = decode(data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    /// Largest label size: the detail view's label is ~88 pt (≈ 265 px @3x). A bigger photo (600 px
    /// from the camera) would be shrunk on the fly without filtering and shimmer as the disc rolls,
    /// so it is resampled once, smoothly, to about the displayed size.
    static let labelPixelSize = 256

    private static func decodeLabel(_ data: Data?) -> UIImage? {
        guard let data,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: labelPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return decode(data) }
        return UIImage(cgImage: image)
    }

    private static func decode(_ data: Data?) -> UIImage? {
        guard let data, let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }
}

#Preview("Disc counts", traits: .sizeThatFitsLayout) {
    VStack(alignment: .leading, spacing: 24) {
        ForEach(1...6, id: \.self) { count in
            AlbumArtwork(
                cover: nil,
                format: count.isMultiple(of: 3) ? .cd : .vinyl,
                discs: Array(repeating: Disc(color: count == 2 ? RGBColor(hex: 0xF21E1D) : nil), count: count)
            )
        }
    }
    .padding()
}

/// The list the albums' discs roll in and out of their sleeve against (see `rollsWithScroll`).
nonisolated struct RollViewport: Equatable, Sendable {
    /// Global frame of the list (List rows don't see its named coordinate spaces).
    var frame: CGRect = .zero
    /// Where the discs are fully out, from the top of `frame`: its middle, except near the top and
    /// bottom of the content, where it follows the first / last album so they show their discs.
    var focus: CGFloat = 0
    /// How much the discs roll in away from the focus: 0 for a list that (almost) doesn't scroll,
    /// where every album shows its discs, up to 1 for a long one.
    var strength: CGFloat = 0

    /// Distance from the edge of the content to the middle of the first / last artwork.
    static let edgeInset: CGFloat = 64
    /// How far past the edges of the list the discs keep rolling in (more than an album).
    static let overscan: CGFloat = 160
    /// Scrolling distance over which the focus eases from the first / last album to the middle
    /// (about three albums), so the albums at the ends roll in gradually.
    static let edgeRamp: CGFloat = 420

    static func focus(height: CGFloat, scrolledFromTop top: CGFloat, fromBottom bottom: CGFloat) -> CGFloat {
        func ease(_ scrolled: CGFloat) -> CGFloat {
            let t = min(max(scrolled / edgeRamp, 0), 1)
            return t * t * (3 - 2 * t)
        }
        let middle = height / 2
        if top < bottom {
            return edgeInset + (middle - edgeInset) * ease(top)
        }
        return height - edgeInset - (middle - edgeInset) * ease(bottom)
    }

    /// Full effect once the list scrolls by at least a screen.
    static func strength(height: CGFloat, scrollable: CGFloat) -> CGFloat {
        guard height > 0 else { return 0 }
        let t = min(max(scrollable / height, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

extension EnvironmentValues {
    @Entry var rollViewport = RollViewport()
}

extension View {
    /// Makes this list the viewport the albums' discs roll in and out of their sleeve against.
    /// Without it, they stay out. `enabled` is not meant to change: the list would be another one.
    @ViewBuilder
    func discsRollViewport(enabled: Bool = true) -> some View {
        if enabled { modifier(DiscsRollViewport()) } else { self }
    }
}

private struct DiscsRollViewport: ViewModifier {
    @State private var viewport = RollViewport()

    func body(content: Content) -> some View {
        content
            .environment(\.rollViewport, viewport)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewport.frame = $0 }
            // Only changes near the top and bottom of the content: in between the focus stays in the middle.
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                let visible = geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom
                let top = geometry.contentOffset.y + geometry.contentInsets.top
                let bottom = geometry.contentSize.height - top - visible
                let scrollable = geometry.contentSize.height - visible
                return [
                    RollViewport.focus(height: visible, scrolledFromTop: top, fromBottom: bottom).rounded(),
                    (RollViewport.strength(height: visible, scrollable: scrollable) * 100).rounded() / 100,
                ]
            } action: { _, values in
                viewport.focus = values[0]
                viewport.strength = values[1]
            }
    }
}
