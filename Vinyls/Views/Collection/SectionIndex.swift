import SwiftUI

extension View {
    /// Letters along the trailing edge of a list, to jump to a section: the system's own from iOS 26
    /// (see `indexLabel`), one drawn like it on iOS 18, whose SwiftUI lists have none.
    @ViewBuilder func sectionIndex(_ labels: [String], isVisible: Bool, scroll: @escaping (String) -> Void) -> some View {
        if #available(iOS 26, *) {
            listSectionIndexVisibility(isVisible ? .visible : .hidden)
        } else {
            overlay(alignment: .trailing) {
                if isVisible, !labels.isEmpty { SectionIndex(labels: labels, scroll: scroll) }
            }
        }
    }

    @ViewBuilder func indexLabel(_ label: String?) -> some View {
        if #available(iOS 26, *) { sectionIndexLabel(label) } else { self }
    }
}

private struct SectionIndex: View {
    let labels: [String]
    let scroll: (String) -> Void

    @State private var current: String?
    @State private var height: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            ForEach(labels, id: \.self) { label in
                Text(verbatim: label)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(minHeight: 10, maxHeight: 15)
            }
        }
        .foregroundStyle(.tint)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = max($0, 1) }
        .frame(width: 24)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { jump(to: Int($0.location.y / height * CGFloat(labels.count))) }
                .onEnded { _ in current = nil }
        )
        .sensoryFeedback(.selection, trigger: current) { _, new in new != nil }
        .padding(.vertical, 8)
        .accessibilityElement()
        .accessibilityLabel("Section Index")
        .accessibilityValue(current ?? labels[0])
        .accessibilityAdjustableAction { direction in
            let index = current.flatMap(labels.firstIndex(of:)) ?? 0
            jump(to: direction == .increment ? index + 1 : index - 1)
        }
    }

    private func jump(to index: Int) {
        let label = labels[min(max(index, 0), labels.count - 1)]
        guard label != current else { return }
        current = label
        scroll(label)
    }
}
