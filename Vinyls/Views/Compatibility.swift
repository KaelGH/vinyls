import SwiftUI

/// iOS 18 keeps its own look wherever iOS 26 brings Liquid Glass.
extension View {
    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
    }

    @ViewBuilder func glassPanel(cornerRadius: CGFloat) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            background(.regularMaterial, in: .rect(cornerRadius: cornerRadius))
        }
    }

    @ViewBuilder func softScrollEdges(_ edges: Edge.Set) -> some View {
        if #available(iOS 26, *) { scrollEdgeEffectStyle(.soft, for: edges) } else { self }
    }

    @ViewBuilder func withoutBottomScrollEdge() -> some View {
        if #available(iOS 26, *) { scrollEdgeEffectHidden(true, for: .bottom) } else { self }
    }

    @ViewBuilder func searchTabBar() -> some View {
        if #available(iOS 26, *) {
            tabViewSearchActivation(.searchTabSelection).tabBarMinimizeBehavior(.onScrollDown)
        } else { self }
    }
}

extension ToolbarContent {
    @ToolbarContentBuilder func withoutSharedBackground() -> some ToolbarContent {
        if #available(iOS 26, *) { sharedBackgroundVisibility(.hidden) } else { self }
    }
}

extension View {
    /// Beside the field on iOS 26; on iOS 18 the button is above the keyboard (see `RootView`).
    @ViewBuilder func searchBarcode(isSearching: Bool, isEmpty: Bool, isCovered: Bool, action: @escaping () -> Void) -> some View {
        if #available(iOS 26, *) {
            searchBarcodeButton(isSearching: isSearching, isEmpty: isEmpty, isCovered: isCovered, action: action)
        } else { self }
    }
}

/// A list row opening a page, without the chevron, which iOS 18 draws whatever
/// `navigationLinkIndicatorVisibility` says unless the link is behind the row.
struct RowLink<Label: View>: View {
    let value: LibraryPage
    @ViewBuilder let label: Label

    var body: some View {
        if #available(iOS 26, *) {
            NavigationLink(value: value) { label }.navigationLinkIndicatorVisibility(.hidden)
        } else {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { NavigationLink(value: value) { EmptyView() }.opacity(0) }
                .accessibilityAddTraits(.isButton)
        }
    }
}

/// Symbols of iOS 26.
nonisolated let albumsSymbol = if #available(iOS 26, *) { "music.note.square.stack" } else { "square.stack" }

/// The search field is above the keyboard on iOS 26, at the top of the screen on iOS 18.
let isSearchFieldAtBottom: Bool = if #available(iOS 26, *) { true } else { false }
