import SwiftUI

/// Header of a section of the search results, as in Mail: tapping it folds or unfolds the section,
/// whose state is kept from one search to the next.
struct ResultsSectionHeader: View {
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
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
    }
}
