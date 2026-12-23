import SwiftUI

extension View {
    /// Asks which physical format was bought when MusicBrainz lists a release as neither vinyl
    /// nor CD ("Digital Media", unknown format), then adds it in that format.
    /// Set `release` to show the question; it is cleared when answered or dismissed.
    func formatChoice(
        for release: Binding<MBRelease?>,
        add: @escaping (MBRelease, MediaFormat) async -> Void
    ) -> some View {
        confirmationDialog(
            "Which Format Do You Own?",
            isPresented: Binding {
                release.wrappedValue != nil
            } set: { shown in
                if !shown { release.wrappedValue = nil }
            },
            titleVisibility: .visible,
            presenting: release.wrappedValue
        ) { pending in
            ForEach(MediaFormat.allCases) { format in
                Button {
                    Task { await add(pending, format) }
                } label: {
                    Text(format.label)
                }
            }
        } message: { _ in
            Text("MusicBrainz doesn't say whether this edition is a vinyl or a CD.")
        }
    }
}
