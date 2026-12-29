import SwiftUI

/// Header of a section of the search results, as in Mail: tapping it folds or unfolds the section,
/// whose state is kept from one search to the next.
struct ResultsSectionHeader: View {
    /// Room every section leaves below what it shows last, for the next title to always be as far:
    /// the one album rows need for their shadow.
    static let bottomInset: CGFloat = 28
    /// Between sections, on top of it. The same for all: the list averages the spacings around an edge.
    static let sectionSpacing: CGFloat = 12

    let title: LocalizedStringKey
    /// Shown while folded, so results aren't thought missing.
    var count: Int?
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.snappy) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.title3.bold())
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 8)
                if !isExpanded, let count {
                    Text(count, format: .number)
                        .font(.body)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            // Folded, the title is what the section shows last: the list leaves 18 pt below its text.
            .padding(.bottom, isExpanded ? 0 : Self.bottomInset - 18)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
    }
}
