import PhotosUI
import SwiftData
import SwiftUI
import UIKit

/// Adds a record MusicBrainz doesn't know: title, artist, format and discs typed by the user,
/// and photos of its cover (and label, for a vinyl). Prefilled with what was searched (the barcode, or the text as title).
struct ManualAlbumForm: View {
    var onAdded: (Album) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var title: String
    @State private var artist = ""
    @State private var year = ""
    @State private var format: MediaFormat = .vinyl
    @State private var discCount = 1
    @State private var edition = ""
    @State private var barcode: String
    @State private var cover: Data?
    @State private var label: Data?
    @State private var coverItem: PhotosPickerItem?
    @State private var labelItem: PhotosPickerItem?
    @State private var camera: PhotoFrame?
    @State private var saving = false
    @State private var confirmingDiscard = false
    @FocusState private var focused: Field?

    private enum Field { case title, artist }

    init(lookup: ReleaseLookup, onAdded: @escaping (Album) -> Void) {
        self.onAdded = onAdded
        switch lookup {
        case .barcode(let code):
            _title = State(initialValue: "")
            _barcode = State(initialValue: code)
        case .text(let text):
            _title = State(initialValue: text)
            _barcode = State(initialValue: "")
        }
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedArtist: String { artist.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedTitle.isEmpty && !trimmedArtist.isEmpty && !saving }
    private var hasChanges: Bool { cover != nil || label != nil || !artist.isEmpty || !year.isEmpty || !edition.isEmpty }

    /// Disc colors read from the edition text ("red vinyl"), as for MusicBrainz editions.
    private var discs: [Disc] {
        SupportColorParser.discs(from: format == .vinyl ? edition : nil, count: discCount)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AlbumArtwork(
                        cover: cover.flatMap(UIImage.init(data:)),
                        format: format,
                        discs: discs,
                        labels: label.flatMap(UIImage.init(data:)).map { [$0] } ?? [],
                        labelStyle: label != nil && format == .vinyl ? .custom : .cover,
                        side: 110,
                        discsOut: 0.45
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .accessibilityHidden(true)
                    .animation(reduceMotion ? nil : .snappy, value: discs)
                    .animation(reduceMotion ? nil : .snappy, value: format)

                    if GuidedCamera.isAvailable {
                        Button("Take a Photo of the Cover", systemImage: "camera") { camera = .cover }
                    }
                    PhotosPicker(selection: $coverItem, matching: .images) {
                        Label("Choose a Cover Image", systemImage: "photo")
                    }
                } footer: {
                    Text("Photograph the cover straight on: it is cropped to a square.")
                }

                if format == .vinyl {
                    Section("Label") {
                        if GuidedCamera.isAvailable {
                            Button("Take a Photo of the Label", systemImage: "camera") { camera = .label }
                        }
                        PhotosPicker(selection: $labelItem, matching: .images) {
                            Label("Choose a Label Image", systemImage: "photo")
                        }
                    }
                }

                Section {
                    TextField("Title", text: $title)
                        .focused($focused, equals: .title)
                        .submitLabel(.next)
                        .onSubmit { focused = .artist }
                    TextField("Artist", text: $artist)
                        .focused($focused, equals: .artist)
                        .textContentType(.name)
                    TextField("Year", text: $year)
                        .keyboardType(.numberPad)
                }

                Section {
                    Picker("Format", selection: $format) {
                        ForEach(MediaFormat.allCases) { format in
                            Text(format.label).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                    Stepper(value: $discCount, in: 1...AlbumArtwork.maxVisibleDiscs) {
                        LabeledContent("Discs", value: discCount.formatted())
                    }
                    if format == .vinyl {
                        TextField("Edition (e.g. red vinyl)", text: $edition)
                    }
                } footer: {
                    if format == .vinyl {
                        Text("The color of the discs is taken from the edition. You can change it later.")
                    }
                }

                Section {
                    TextField("Barcode", text: $barcode)
                        .keyboardType(.numberPad)
                        .font(.body.monospacedDigit())
                }
            }
            .navigationTitle("New Record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        if hasChanges { confirmingDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard This Record?", isPresented: $confirmingDiscard) {
                        Button("Discard", role: .destructive) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", systemImage: "checkmark") { Task { await save() } }
                        .disabled(!canSave)
                }
            }
            .task(id: coverItem) {
                guard let coverItem, let data = try? await coverItem.loadTransferable(type: Data.self) else { return }
                await setCover(data)
                self.coverItem = nil
            }
            .task(id: labelItem) {
                guard let labelItem, let data = try? await labelItem.loadTransferable(type: Data.self) else { return }
                let square = await AlbumImporter.downsample(data, maxPixelSize: 600, square: true)
                withAnimation { label = square }
                self.labelItem = nil
            }
            .fullScreenCover(item: $camera) { frame in
                // Already cropped square and sized by the camera.
                GuidedCamera(frame: frame) { data in
                    withAnimation {
                        if frame == .cover { cover = data } else { label = data }
                    }
                }
            }
            .onAppear { focused = title.isEmpty ? .title : .artist }
        }
        .interactiveDismissDisabled(hasChanges)
    }

    private func setCover(_ data: Data) async {
        let square = await AlbumImporter.downsample(data, maxPixelSize: 600, square: true)
        withAnimation { cover = square }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let digits = barcode.filter(\.isNumber)
        let album = await AlbumImporter.addManualAlbum(
            title: trimmedTitle,
            artist: trimmedArtist,
            year: Int(year.filter(\.isNumber)),
            format: format,
            discCount: discCount,
            edition: format == .vinyl ? edition.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            barcode: digits.isEmpty ? nil : digits,
            cover: cover,
            label: format == .vinyl ? label : nil,
            into: modelContext
        )
        dismiss()
        onAdded(album)
    }
}
