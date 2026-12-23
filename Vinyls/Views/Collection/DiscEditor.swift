import PhotosUI
import SwiftUI
import UIKit

/// Sheet to correct how an album looks: its cover and label (images from the photo library),
/// the discs' count and, for vinyls, their style (black / colored / splatter), translucency and
/// the two colors (background + splatter). CDs are always silver. Edits a draft, saved on confirm.
struct DiscEditor: View {
    let album: Album

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var discs: [Disc]
    @State private var sameForAll: Bool
    @State private var labelStyle: LabelStyle
    @State private var customCover: Data?
    @State private var customLabel: Data?
    @State private var coverItem: PhotosPickerItem?
    @State private var labelItem: PhotosPickerItem?
    @State private var confirmingDiscard = false

    /// How far the discs are pulled out of the sleeve in the preview, so their labels show.
    private static let previewDiscsOut: CGFloat = 0.45

    init(album: Album) {
        self.album = album
        _discs = State(initialValue: album.discs)
        _sameForAll = State(initialValue: Set(album.discs).count <= 1)
        _labelStyle = State(initialValue: album.labelStyle)
        _customCover = State(initialValue: album.customCoverData)
        _customLabel = State(initialValue: album.customLabelData)
    }

    private var hasRealLabels: Bool { album.labelPhotosData != nil }

    /// Without a real label photo, "Real" displays the cover: show that in the picker.
    /// The stored value stays "Real" so a label found later on MusicBrainz is used automatically.
    private var shownLabelStyle: Binding<LabelStyle> {
        Binding {
            !hasRealLabels && labelStyle == .real ? .cover : labelStyle
        } set: { style in
            labelStyle = style
        }
    }
    private var hasChanges: Bool {
        discs != album.discs || labelStyle != album.labelStyle
            || customCover != album.customCoverData || customLabel != album.customLabelData
    }

    private var previewCover: UIImage? {
        customCover == album.customCoverData ? CoverCache.image(for: album) : CoverCache.image(customCover ?? album.coverData)
    }

    private var previewLabels: [UIImage] {
        if labelStyle == .custom, customLabel != album.customLabelData {
            return CoverCache.image(customLabel).map { [$0] } ?? []
        }
        return CoverCache.labels(for: album, style: labelStyle)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AlbumArtwork(
                        cover: previewCover,
                        format: album.format,
                        discs: discs,
                        labels: previewLabels,
                        labelStyle: labelStyle,
                        side: 110,
                        discsOut: Self.previewDiscsOut
                    )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                        .animation(reduceMotion ? nil : .snappy, value: discs)
                        .animation(reduceMotion ? nil : .snappy, value: labelStyle)
                        .animation(reduceMotion ? nil : .snappy, value: discs.count)
                    Stepper(value: discCount, in: 1...AlbumArtwork.maxVisibleDiscs) {
                        LabeledContent("Discs", value: discs.count.formatted())
                    }
                    if album.format == .vinyl, discs.count > 1 {
                        Toggle("Same Look for All Discs", isOn: $sameForAll.animation())
                    }
                } footer: {
                    if let edition = album.edition, !edition.isEmpty {
                        Text("MusicBrainz edition: \(edition)")
                    }
                }

                Section("Cover") {
                    PhotosPicker(selection: $coverItem, matching: .images) {
                        Label("Choose a Cover Image", systemImage: "photo")
                    }
                    if customCover != nil {
                        Button("Use the MusicBrainz Cover", systemImage: "arrow.counterclockwise") {
                            withAnimation { customCover = nil }
                        }
                    }
                }

                if album.format == .vinyl {
                    Section {
                        Picker("Label", selection: shownLabelStyle) {
                            Text("Real").tag(LabelStyle.real)
                                .selectionDisabled(!hasRealLabels)
                            Text("Cover").tag(LabelStyle.cover)
                            Text("Blank").tag(LabelStyle.blank)
                            Text("Photo").tag(LabelStyle.custom)
                                .selectionDisabled(customLabel == nil)
                        }
                        .pickerStyle(.segmented)
                        PhotosPicker(selection: $labelItem, matching: .images) {
                            Label("Choose a Label Image", systemImage: "photo")
                        }
                    } header: {
                        Text("Label")
                    } footer: {
                        if !hasRealLabels {
                            Text("No photo of this pressing on MusicBrainz yet, so the real label isn't available.")
                        }
                    }
                }

                if album.format == .vinyl {
                    if sameForAll || discs.count == 1 {
                        DiscFields(disc: allDiscs)
                    } else {
                        ForEach(discs.indices, id: \.self) { index in
                            DiscFields(disc: $discs[index], title: "Disc \(index + 1)")
                        }
                    }

                    Section {
                        Button("Restore Edition Colors", systemImage: "arrow.counterclockwise", action: restore)
                    }
                }
            }
            // The selection is cleared once loaded, so picking the same photo again still triggers a load.
            .task(id: coverItem) {
                guard let data = await Self.loadImage(coverItem) else { return }
                coverItem = nil
                withAnimation { customCover = data }
            }
            .task(id: labelItem) {
                guard let data = await Self.loadImage(labelItem) else { return }
                labelItem = nil
                withAnimation {
                    customLabel = data
                    labelStyle = .custom
                }
            }
            .navigationTitle(album.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        if hasChanges { confirmingDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard Changes?", isPresented: $confirmingDiscard) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        save()
                        dismiss()
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        // With unsaved changes, swiping the sheet down asks first (Cancel's question) instead of
        // silently losing them.
        .interactiveDismissDisabled(hasChanges)
    }

    private func save() {
        guard hasChanges else { return }
        if customCover != album.customCoverData || customLabel != album.customLabelData {
            album.customCoverData = customCover
            album.customLabelData = customLabel
            album.artworkVersion += 1
        }
        album.discs = discs
        album.labelStyle = labelStyle
    }

    /// A picked photo, cropped to its centered square (covers and labels are square) and
    /// re-encoded small enough to store (600 px: sharp on the detail view's largest artwork).
    private static func loadImage(_ item: PhotosPickerItem?) async -> Data? {
        guard let item, let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        return await AlbumImporter.downsample(data, maxPixelSize: 600, square: true)
    }

    /// Editing "all discs" edits the first one and copies it to the others.
    private var allDiscs: Binding<Disc> {
        Binding {
            discs[0]
        } set: { newValue in
            discs = Array(repeating: newValue, count: discs.count)
        }
    }

    private var discCount: Binding<Int> {
        Binding {
            discs.count
        } set: { count in
            if count < discs.count {
                discs.removeLast(discs.count - count)
            } else {
                discs.append(contentsOf: Array(repeating: discs.last ?? .standard, count: count - discs.count))
            }
        }
    }

    /// Recomputes the look from the stored MusicBrainz edition text and the cover palette
    /// (measured off the main thread).
    private func restore() {
        Task {
            var palette: [RGBColor] = []
            if let cover = album.coverData { palette = await AlbumImporter.coverPalette(cover) }
            apply(palette: palette)
        }
    }

    private func apply(palette: [RGBColor]) {
        withAnimation {
            discs = SupportColorParser.discs(
                from: album.edition,
                count: discs.count,
                coverPalette: palette,
                photoLooks: album.photoLooks ?? []
            )
            sameForAll = Set(discs).count <= 1
        }
    }
}

/// Style, translucency and colors of one vinyl.
private struct DiscFields: View {
    @Binding var disc: Disc
    var title: LocalizedStringKey?

    enum Style: Hashable { case black, colored, splatter }

    var body: some View {
        Section {
            Picker("Style", selection: style) {
                Text("Black").tag(Style.black)
                Text("Colored").tag(Style.colored)
                Text("Splatter").tag(Style.splatter)
            }
            .pickerStyle(.segmented)

            if style.wrappedValue != .black {
                ColorPicker("Background", selection: color(\.color, fallback: SupportColorParser.clear), supportsOpacity: false)
            }
            if style.wrappedValue == .splatter {
                ColorPicker("Splatter", selection: color(\.splatter, fallback: SupportColorParser.defaultSplatter), supportsOpacity: false)
            }
            Toggle("Translucent", isOn: $disc.isTranslucent)
        } header: {
            if let title { Text(title) }
        }
    }

    /// Last background / splatter colors, kept while the style hides them
    /// (Colored → Black → Colored restores the same color).
    @State private var lastColor: RGBColor?
    @State private var lastSplatter: RGBColor?

    private var style: Binding<Style> {
        Binding {
            disc.splatter != nil ? .splatter : disc.color != nil ? .colored : .black
        } set: { style in
            remember()
            switch style {
            case .black:
                disc.color = nil
                disc.splatter = nil
            case .colored:
                disc.color = lastColor ?? SupportColorParser.clear
                disc.splatter = nil
            case .splatter:
                let base = lastColor ?? RGBColor(hex: 0xF21E1D)
                disc.color = base
                disc.splatter = lastSplatter ?? SupportColorParser.companion(of: base)
            }
        }
    }

    private func remember() {
        if let color = disc.color { lastColor = color }
        if let splatter = disc.splatter { lastSplatter = splatter }
    }

    private func color(_ keyPath: WritableKeyPath<Disc, RGBColor?>, fallback: RGBColor) -> Binding<Color> {
        Binding {
            (disc[keyPath: keyPath] ?? fallback).swiftUIColor
        } set: { color in
            disc[keyPath: keyPath] = RGBColor(color)
            remember()
        }
    }
}

extension RGBColor {
    /// Converts a picked SwiftUI color to Display P3 components, so the wide-gamut colors
    /// the iPhone screen can show (and the color picker offers) are not clipped to sRGB.
    init(_ color: Color) {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let cgColor = UIColor(color).cgColor
        guard let converted = cgColor.converted(to: p3, intent: .defaultIntent, options: nil),
              let c = converted.components, c.count >= 3
        else {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            self.init(min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1))
            return
        }
        self.init(min(max(c[0], 0), 1), min(max(c[1], 0), 1), min(max(c[2], 0), 1))
        isDisplayP3 = true
    }
}

#if DEBUG
#Preview {
    DiscEditor(album: Album(
        releaseID: "preview", title: "Minecraft Volume Beta", artist: "C418", format: .vinyl,
        discs: Array(repeating: Disc(color: RGBColor(hex: 0xF21E1D), splatter: RGBColor(hex: 0xFFD60A)), count: 2),
        edition: "Fire Splatter"
    ))
}
#endif
