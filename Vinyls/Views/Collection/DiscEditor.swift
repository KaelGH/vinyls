import PhotosUI
import SwiftUI
import UIKit

/// Sheet to correct how an album looks: its cover and label (photo or image), the discs' count
/// and, for vinyls, their style (black / colored / splatter), translucency and colors.
/// The preview stays pinned above the settings, which are split in tabs (Discs / Label / Cover)
/// so each fits about one screen and every change shows on the record right away.
/// CDs are always silver: only their cover and count are edited. Edits a draft, saved on confirm.
struct DiscEditor: View {
    let album: Album

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var discs: [Disc]
    /// Disc being edited; `nil` edits all of them at once.
    @State private var selectedDisc: Int?
    @State private var labelStyle: LabelStyle
    @State private var blankLabelColor: RGBColor?
    @State private var customCover: Data?
    @State private var customLabel: Data?
    @State private var coverItem: PhotosPickerItem?
    @State private var labelItem: PhotosPickerItem?
    @State private var camera: PhotoFrame?
    @State private var confirmingDiscard = false
    @State private var tab: Tab = .discs
    /// Main colors of the cover shown, offered first as swatches.
    @State private var coverPalette: [RGBColor] = []

    enum Tab: Hashable { case discs, label, cover }

    /// How far the discs are pulled out of the sleeve in the preview, so their labels show.
    private static let previewDiscsOut: CGFloat = 0.45
    private static let previewSide: CGFloat = 130

    init(album: Album) {
        self.album = album
        _discs = State(initialValue: album.discs)
        _selectedDisc = State(initialValue: Set(album.discs).count <= 1 ? nil : 0)
        _labelStyle = State(initialValue: album.labelStyle)
        _blankLabelColor = State(initialValue: album.blankLabelColor)
        _customCover = State(initialValue: album.customCoverData)
        _customLabel = State(initialValue: album.customLabelData)
    }

    private var isVinyl: Bool { album.format == .vinyl }
    private var hasRealLabels: Bool { album.labelPhotosData != nil }

    private var hasChanges: Bool {
        discs != album.discs || labelStyle != album.labelStyle || blankLabelColor != album.blankLabelColor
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
            VStack(spacing: 0) {
                preview
                if isVinyl {
                    Picker("Settings", selection: $tab) {
                        Text("Discs").tag(Tab.discs)
                        Text("Label").tag(Tab.label)
                        Text("Cover").tag(Tab.cover)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(.horizontal)
                    .padding(.bottom, 10)
                }
                Form {
                    if isVinyl {
                        switch tab {
                        case .discs: discsTab
                        case .label: labelTab
                        case .cover: coverTab
                        }
                    } else {
                        Section { countStepper }
                        coverTab
                    }
                }
                .contentMargins(.top, 8, for: .scrollContent)
            }
            .background(Color(.systemGroupedBackground))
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
            .task(id: customCover) {
                guard isVinyl, let data = customCover ?? album.coverData else { coverPalette = []; return }
                coverPalette = await AlbumImporter.coverPalette(data)
            }
            .fullScreenCover(item: $camera) { frame in
                GuidedCamera(frame: frame) { data in
                    withAnimation {
                        if frame == .cover {
                            customCover = data
                        } else {
                            customLabel = data
                            labelStyle = .custom
                        }
                    }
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

    // MARK: Preview

    /// Always visible above the settings, so every change shows on the record. Drawn on its own
    /// card (like a form section), independent from the detail view's artwork.
    private var preview: some View {
        VStack(spacing: 8) {
            AlbumArtwork(
                cover: previewCover,
                format: album.format,
                discs: discs,
                labels: previewLabels,
                labelStyle: labelStyle,
                blankLabelColor: blankLabelColor,
                side: Self.previewSide,
                discsOut: Self.previewDiscsOut
            )
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            .animation(reduceMotion ? nil : .snappy, value: discs)
            .animation(reduceMotion ? nil : .snappy, value: labelStyle)
            .animation(reduceMotion ? nil : .snappy, value: blankLabelColor)
            .animation(reduceMotion ? nil : .snappy, value: discs.count)
            if let edition = album.edition, !edition.isEmpty, !album.isManual {
                Text("MusicBrainz edition: \(edition)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26))
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    // MARK: Discs

    @ViewBuilder private var discsTab: some View {
        Section {
            countStepper
            if discs.count > 1 {
                DiscChips(count: discs.count, selection: $selectedDisc.animation())
            }
        }
        DiscFields(disc: editedDisc, palette: coverPalette)
            .id(selectedDisc)
        Section {
            Button("Restore Edition Colors", systemImage: "arrow.counterclockwise", action: restore)
        }
    }

    private var countStepper: some View {
        Stepper(value: discCount, in: 1...AlbumArtwork.maxVisibleDiscs) {
            LabeledContent("Discs", value: discs.count.formatted())
        }
    }

    /// The selected disc, or all of them (editing the first and copying it to the others).
    private var editedDisc: Binding<Disc> {
        if let index = selectedDisc, discs.indices.contains(index) { return $discs[index] }
        return Binding {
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
            if count == 1 { selectedDisc = nil }
            if let index = selectedDisc, index >= count { selectedDisc = count - 1 }
        }
    }

    // MARK: Label

    @ViewBuilder private var labelTab: some View {
        Section {
            HStack(alignment: .top, spacing: 8) {
                labelTile("Real", style: .real, image: CoverCache.labels(for: album, style: .real).first, disabled: !hasRealLabels)
                labelTile("Cover", style: .cover, image: previewCover, disabled: false)
                labelTile("Blank", style: .blank, image: nil, disabled: false)
                labelTile("Photo", style: .custom, image: CoverCache.image(customLabel), disabled: customLabel == nil)
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
        } footer: {
            if !hasRealLabels, !album.isManual {
                Text("No photo of this pressing on MusicBrainz yet, so the real label isn't available.")
            }
        }
        if shownLabelStyle == .blank {
            Section("Label Color") {
                Toggle("Same Color as the Disc", isOn: labelFollowsDisc.animation())
                if blankLabelColor != nil {
                    SwatchGrid(selection: labelColor, palette: coverPalette)
                }
            }
        }
        Section {
            if GuidedCamera.isAvailable {
                Button("Take a Photo of the Label", systemImage: "camera") { camera = .label }
            }
            PhotosPicker(selection: $labelItem, matching: .images) {
                Label("Choose a Label Image", systemImage: "photo")
            }
        } footer: {
            Text("The label is the same on every disc.")
        }
    }

    /// Without a real label photo, "Real" displays the cover: that tile shows as selected.
    /// The stored value stays "Real" so a label found later on MusicBrainz is used automatically.
    private var shownLabelStyle: LabelStyle {
        !hasRealLabels && labelStyle == .real ? .cover : labelStyle
    }

    /// On: the blank label takes each disc's color (`nil`); off: one color chosen for all.
    private var labelFollowsDisc: Binding<Bool> {
        Binding {
            blankLabelColor == nil
        } set: { follows in
            blankLabelColor = follows ? nil : (discs.first?.color ?? RGBColor(hex: 0xF4F3EE))
        }
    }

    private var labelColor: Binding<RGBColor> {
        Binding { blankLabelColor ?? RGBColor(hex: 0xF4F3EE) } set: { blankLabelColor = $0 }
    }

    private func labelTile(_ title: LocalizedStringKey, style: LabelStyle, image: UIImage?, disabled: Bool) -> some View {
        let disc = discs[selectedDisc.flatMap { discs.indices.contains($0) ? $0 : nil } ?? 0]
        return ChoiceTile(title: title, isSelected: shownLabelStyle == style) {
            withAnimation { labelStyle = style }
        } thumbnail: {
            VinylDisc(disc: disc, label: image.map(Image.init(uiImage:)), labelColor: style == .blank ? blankLabelColor : nil, diameter: 56)
        }
        .disabled(disabled)
    }

    // MARK: Cover

    @ViewBuilder private var coverTab: some View {
        Section {
            HStack(spacing: 14) {
                Group {
                    if let previewCover {
                        Image(uiImage: previewCover).resizable().scaledToFill()
                    } else {
                        Image(systemName: "music.note").font(.title).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 64, height: 64)
                .background(Color(.tertiarySystemFill))
                .clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(coverName).font(.headline)
                    if customCover == nil, !album.isManual, album.coverData != nil {
                        Text("Cover Art Archive").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
        Section {
            if GuidedCamera.isAvailable {
                Button("Take a Photo of the Cover", systemImage: "camera") { camera = .cover }
            }
            PhotosPicker(selection: $coverItem, matching: .images) {
                Label("Choose a Cover Image", systemImage: "photo")
            }
            if customCover != nil {
                Button(
                    album.isManual ? LocalizedStringKey("Use the Original Photo") : "Use the MusicBrainz Cover",
                    systemImage: "arrow.counterclockwise"
                ) {
                    withAnimation { customCover = nil }
                }
            }
        } footer: {
            if isVinyl {
                Text("The colors offered for the discs follow the cover.")
            }
        }
    }

    private var coverName: LocalizedStringKey {
        if customCover != nil, customCover != album.coverData || !album.isManual { return "Your Photo" }
        if previewCover == nil { return "No Cover" }
        return album.isManual ? "Your Photo" : "MusicBrainz Cover"
    }

    // MARK: Saving

    private func save() {
        guard hasChanges else { return }
        CollectionHistory.shared.edit(album) {
            if customCover != album.customCoverData || customLabel != album.customLabelData {
                album.customCoverData = customCover
                album.customLabelData = customLabel
                album.artworkVersion += 1
            }
            album.discs = discs
            album.labelStyle = labelStyle
            album.blankLabelColor = blankLabelColor
        }
    }

    /// A picked photo, cropped to its centered square (covers and labels are square) and
    /// re-encoded small enough to store (600 px: sharp on the detail view's largest artwork).
    private static func loadImage(_ item: PhotosPickerItem?) async -> Data? {
        guard let item, let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        return await AlbumImporter.downsample(data, maxPixelSize: 600, square: true)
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
            selectedDisc = Set(discs).count <= 1 ? nil : 0
        }
    }
}

/// "All" plus one chip per disc: which disc the settings below change.
private struct DiscChips: View {
    let count: Int
    @Binding var selection: Int?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip("All Discs", value: nil)
                ForEach(0..<count, id: \.self) { index in
                    chip("Disc \(index + 1)", value: index)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: LocalizedStringKey, value: Int?) -> some View {
        let isSelected = selection == value
        return Button {
            selection = value
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .foregroundStyle(isSelected ? Color(.systemBackground) : .primary)
                .background(isSelected ? Color.primary : Color(.tertiarySystemFill), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A choice shown as a picture with its name under it, outlined when selected.
private struct ChoiceTile<Thumbnail: View>: View {
    let title: LocalizedStringKey
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let thumbnail: Thumbnail
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                thumbnail
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: isSelected ? 2 : 0)
            }
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Style, colors and translucency of one vinyl (or of all of them).
private struct DiscFields: View {
    @Binding var disc: Disc
    /// Main colors of the cover, offered before the common ones.
    let palette: [RGBColor]

    enum Style: Hashable { case black, colored, splatter }

    var body: some View {
        Section("Style") {
            HStack(spacing: 8) {
                styleTile("Black", .black, sample: Disc(color: nil))
                styleTile("Colored", .colored, sample: Disc(color: disc.color ?? lastColor ?? SupportColorParser.clear))
                styleTile("Splatter", .splatter, sample: Disc(
                    color: disc.color ?? lastColor ?? Self.splatterBase,
                    splatter: disc.splatter ?? lastSplatter ?? SupportColorParser.defaultSplatter
                ))
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
        }
        if style.wrappedValue != .black {
            Section("Background") {
                SwatchGrid(selection: color(\.color, fallback: SupportColorParser.clear), palette: palette)
            }
        }
        if style.wrappedValue == .splatter {
            Section("Splatter") {
                SwatchGrid(selection: color(\.splatter, fallback: SupportColorParser.defaultSplatter), palette: palette)
            }
        }
        Section {
            Toggle("Translucent", isOn: $disc.isTranslucent.animation())
        }
    }

    private static let splatterBase = RGBColor(hex: 0xF21E1D)

    private func styleTile(_ title: LocalizedStringKey, _ value: Style, sample: Disc) -> some View {
        ChoiceTile(title: title, isSelected: style.wrappedValue == value) {
            withAnimation { style.wrappedValue = value }
        } thumbnail: {
            VinylDisc(disc: sample, diameter: 52)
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
                let base = lastColor ?? Self.splatterBase
                disc.color = base
                disc.splatter = lastSplatter ?? SupportColorParser.companion(of: base)
            }
        }
    }

    private func remember() {
        if let color = disc.color { lastColor = color }
        if let splatter = disc.splatter { lastSplatter = splatter }
    }

    private func color(_ keyPath: WritableKeyPath<Disc, RGBColor?>, fallback: RGBColor) -> Binding<RGBColor> {
        Binding {
            disc[keyPath: keyPath] ?? fallback
        } set: { color in
            disc[keyPath: keyPath] = color
            remember()
        }
    }
}

/// Color swatches: the cover's colors, then common pressing colors, then the full color picker.
/// A tap changes the preview at once, with no sheet covering it.
private struct SwatchGrid: View {
    @Binding var selection: RGBColor
    let palette: [RGBColor]

    private static let common: [(LocalizedStringKey, RGBColor)] = [
        ("Clear", SupportColorParser.clear),
        ("White", RGBColor(hex: 0xF4F3EE)),
        ("Red", RGBColor(hex: 0xD62828)),
        ("Orange", RGBColor(hex: 0xF77F00)),
        ("Yellow", RGBColor(hex: 0xFCBF49)),
        ("Green", RGBColor(hex: 0x2A9D5C)),
        ("Blue", RGBColor(hex: 0x1D6FD8)),
        ("Purple", RGBColor(hex: 0x7B4FD6)),
        ("Pink", RGBColor(hex: 0xEC6BA8)),
    ]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 34, maximum: 44), spacing: 10)], spacing: 10) {
            ForEach(Array(palette.prefix(4).enumerated()), id: \.offset) { index, color in
                swatch(color, name: "Cover Color \(index + 1)")
            }
            ForEach(Self.common, id: \.1) { name, color in
                swatch(color, name: name)
            }
            ColorPicker("Other Color", selection: pickerColor, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 34, height: 34)
        }
        .padding(.vertical, 4)
    }

    private var pickerColor: Binding<Color> {
        Binding { selection.swiftUIColor } set: { selection = RGBColor($0) }
    }

    private func swatch(_ color: RGBColor, name: LocalizedStringKey) -> some View {
        let isSelected = color == selection
        return Button {
            withAnimation { selection = color }
        } label: {
            Circle()
                .fill(color.swiftUIColor)
                .overlay { Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 1) }
                .padding(isSelected ? 4 : 0)
                .overlay { Circle().strokeBorder(Color.primary, lineWidth: isSelected ? 2 : 0) }
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
