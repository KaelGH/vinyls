import SwiftData
import SwiftUI
import UIKit

/// Lists the MusicBrainz releases matching a barcode / text and adds the chosen one, or lets the
/// user describe the record themselves when MusicBrainz doesn't know it.
struct ReleasePicker: View {
    let lookup: ReleaseLookup
    /// Opens the search tab: a scanned barcode MusicBrainz doesn't know may still be found by title.
    var onSearch: (() -> Void)?
    var onImported: (Album) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var phase: Phase = .loading
    @State private var importing: MBRelease.ID?
    /// Release waiting for the user to say which format they own.
    @State private var choosingFormat: MBRelease?
    @State private var message: String?
    @State private var loadingMore = false
    @State private var addingManually = false

    private enum Phase {
        case loading
        case loaded(ReleaseResults)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
                .alert(
                    message ?? "",
                    isPresented: Binding { message != nil } set: { if !$0 { message = nil } }
                ) {
                    Button("OK") { dismiss() }
                }
        }
        .task(id: lookup) { await load() }
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $addingManually) {
            ManualAlbumForm(lookup: lookup) { album in
                dismiss()
                onImported(album)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView("Searching…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ContentUnavailableView {
                Label("Search Failed", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try Again") { Task { await load() } }
                Button("Add Manually", systemImage: "square.and.pencil") { addingManually = true }
            }
        case .loaded(let results) where results.releases.isEmpty:
            ContentUnavailableView {
                Label("No Release Found", systemImage: "questionmark.circle")
            } description: {
                Text("This record isn't listed online yet. You can add it yourself, with a photo of its cover.")
            } actions: {
                if case .barcode = lookup, let onSearch {
                    Button("Search by Title or Artist", systemImage: "magnifyingglass") {
                        dismiss()
                        onSearch()
                    }
                    .buttonStyle(.glassProminent)
                    Button("Add Manually", systemImage: "square.and.pencil") { addingManually = true }
                } else {
                    Button("Add Manually", systemImage: "square.and.pencil") { addingManually = true }
                        .buttonStyle(.glassProminent)
                }
            }
        case .loaded(let results):
            List {
                Section {
                    ForEach(results.releases) { release in
                        Button { choose(release) } label: {
                            ReleaseRow(release: release, state: importing == release.id ? .importing : .available)
                        }
                        // List buttons tint their whole label with the accent color: keep text in label colors.
                        .foregroundStyle(.primary)
                        .disabled(importing != nil)
                    }
                    if results.hasMore {
                        MoreResultsButton(isLoading: loadingMore) { await loadMore(results) }
                    }
                } header: {
                    ReleaseMatchNote(match: results.match)
                } footer: {
                    if case .catalog = results.source {
                        VStack(alignment: .leading, spacing: 4) {
                            if case .barcode = lookup, results.releases.count > 1 {
                                Text("Several pressings share this barcode. The catalog number on the spine or the label tells them apart.")
                            }
                            Text("Data provided by Discogs")
                        }
                    }
                }
                ManualAddSection { addingManually = true }
            }
            .formatChoice(for: $choosingFormat) { release, format in await add(release, as: format) }
        }
    }

    private var title: LocalizedStringKey {
        switch lookup {
        case .barcode(let code): "Barcode \(code)"
        case .text(let text): "“\(text)”"
        }
    }

    private func load() async {
        phase = .loading
        do {
            let results = switch lookup {
            case .barcode(let code): try await ReleaseSearch.releases(barcode: code)
            case .text(let text): try await ReleaseSearch.releases(matching: text)
            }
            phase = .loaded(results.vinylAndCDFirst)
            ReleaseSearch.prefetchCovers(of: results)
        } catch is CancellationError {
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func loadMore(_ results: ReleaseResults) async {
        loadingMore = true
        defer { loadingMore = false }
        guard let more = try? await ReleaseSearch.more(results) else { return }
        phase = .loaded(more.vinylAndCDFirst)
    }

    private func choose(_ release: MBRelease) {
        if release.format == nil {
            choosingFormat = release
        } else {
            Task { await add(release) }
        }
    }

    private func add(_ release: MBRelease, as format: MediaFormat? = nil) async {
        importing = release.id
        defer { importing = nil }
        switch await AlbumImporter.importRelease(release, as: format, into: modelContext) {
        case .added(let album):
            dismiss()
            onImported(album)
        case .alreadyOwned(let album):
            message = String(localized: "“\(album.title)” is already in your collection.")
        }
    }
}

extension ReleaseResults {
    /// Vinyl and CD first: they are what this app displays (the order is otherwise MusicBrainz's).
    var vinylAndCDFirst: ReleaseResults {
        var sorted = self
        sorted.releases = releases.enumerated()
            .sorted { lhs, rhs in
                let (l, r) = (lhs.element.format != nil, rhs.element.format != nil)
                return l != r ? l : lhs.offset < rhs.offset
            }
            .map(\.element)
        return sorted
    }
}

/// Says when the results come from a relaxed search, so an unexpected list makes sense.
struct ReleaseMatchNote: View {
    let match: ReleaseResults.Match

    var body: some View {
        switch match {
        case .exact: EmptyView()
        case .anyFormat: Text("No vinyl or CD with these words: editions in other formats")
        }
    }
}

/// Last row of a results list when MusicBrainz has more.
struct MoreResultsButton: View {
    let isLoading: Bool
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            HStack {
                Text("Show More Results")
                if isLoading {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(isLoading)
    }
}

/// "Not listed?" section closing a results list.
struct ManualAddSection: View {
    let action: () -> Void

    var body: some View {
        Section {
            Button("Add Manually", systemImage: "square.and.pencil", action: action)
        } footer: {
            Text("Your record isn't listed? Describe it yourself, with a photo of its cover.")
        }
    }
}

/// A MusicBrainz release in a results list: format, title, artist, edition, barcode and its add state.
struct ReleaseRow: View {
    enum AddState { case available, importing, owned }

    let release: MBRelease
    var showsCover = false
    var state: AddState = .available

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var iconWidth: CGFloat = 32

    var body: some View {
        // At accessibility text sizes the cover goes above the text, which then gets the full width.
        let leading = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 12) {
            leading {
                if showsCover {
                    ReleaseThumbnail(release: release)
                } else {
                    Image(systemName: release.format == .cd ? "opticaldisc" : "record.circle")
                        .font(.title2)
                        .foregroundStyle(.tint)
                        .frame(width: iconWidth)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(release.title).font(.body).foregroundStyle(.primary)
                    Text(release.artistName).font(.subheadline).foregroundStyle(.secondary)
                    Text(release.formatSummary).font(.footnote).foregroundStyle(.secondary)
                    if let edition = release.disambiguation, !edition.isEmpty {
                        Text(edition).font(.footnote).foregroundStyle(.secondary).italic()
                    }
                    if let barcode = release.barcode, !barcode.isEmpty {
                        BarcodeText(barcode: barcode)
                    }
                }
            }
            Spacer(minLength: 0)
            switch state {
            case .importing:
                ProgressView()
            case .owned:
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            case .available:
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .owned ? Text("In your collection") : Text(verbatim: ""))
        .accessibilityHint(state == .available ? Text("Adds this release to your collection") : Text(verbatim: ""))
    }
}

/// Small front cover from the Cover Art Archive: the edition's own, else the album's (release group),
/// with a format symbol while loading or when there is none.
private struct ReleaseThumbnail: View {
    let release: MBRelease
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 56
    @State private var image: UIImage?

    private var candidates: [URL] {
        MusicBrainzClient.thumbnailURLs(releaseID: release.id, releaseGroupID: release.releaseGroup?.id)
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: min(side, 96), height: min(side, 96))
        .clipShape(.rect(cornerRadius: 4))
        .accessibilityHidden(true)
        .task(id: candidates) { image = await ThumbnailCache.image(from: candidates) }
    }

    private var placeholder: some View {
        Image(systemName: release.format == .cd ? "opticaldisc" : "record.circle")
            .font(.title2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.tertiarySystemFill))
    }
}

/// Cover Art Archive thumbnails of the search results: kept in memory and on disk (they don't
/// change), and covers known to be missing aren't asked for again, so scrolling back or searching
/// the same thing again downloads nothing.
enum ThumbnailCache {
    private static let images: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 300
        return cache
    }()
    private static var missing: Set<URL> = []

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.urlCache = URLCache(memoryCapacity: 4_000_000, diskCapacity: 50_000_000)
        return URLSession(configuration: configuration)
    }()

    /// The first of `urls` already loaded (in memory, or on disk), without going to the network.
    static func cachedData(from urls: [URL]) -> Data? {
        for url in urls {
            if let image = images.object(forKey: url as NSURL), let data = image.jpegData(compressionQuality: 0.9) {
                return data
            }
            if let cached = session.configuration.urlCache?.cachedResponse(for: URLRequest(url: url)),
               (cached.response as? HTTPURLResponse)?.statusCode == 200 {
                return cached.data
            }
        }
        return nil
    }

    /// The first of `urls` that exists.
    static func image(from urls: [URL]) async -> UIImage? {
        for url in urls {
            if let cached = images.object(forKey: url as NSURL) { return cached }
            guard !missing.contains(url) else { continue }
            guard let (data, response) = try? await session.data(from: url) else { return nil }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = await UIImage(data: data)?.byPreparingForDisplay()
            else {
                if (response as? HTTPURLResponse)?.statusCode == 404 { missing.insert(url) }
                continue
            }
            images.setObject(image, forKey: url as NSURL)
            return image
        }
        return nil
    }
}
