import SwiftUI
import UIKit

/// The app's home screen icons: a record in each of its looks.
enum AppIcon: String, CaseIterable, Identifiable {
    case black, cream, blue, splatter, green

    var id: Self { self }

    /// Name of the alternate icon set in the asset catalog; `nil` for the primary icon.
    var alternateName: String? {
        switch self {
        case .black: nil
        case .cream: "AppIconCream"
        case .blue: "AppIconBlue"
        case .splatter: "AppIconSplatter"
        case .green: "AppIconGreen"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .black: "Black"
        case .cream: "Cream"
        case .blue: "Blue"
        case .splatter: "Splatter"
        case .green: "Green"
        }
    }

    /// Small copy of the icon shown in the picker (app icon sets can't be displayed directly).
    var preview: ImageResource {
        switch self {
        case .black: .iconPreviewBlack
        case .cream: .iconPreviewCream
        case .blue: .iconPreviewBlue
        case .splatter: .iconPreviewSplatter
        case .green: .iconPreviewGreen
        }
    }

    static var current: AppIcon {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternateName == name } ?? .black
    }
}

/// Sheet to choose the home screen icon.
struct AppIconPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection = AppIcon.current
    @State private var error: String?
    @ScaledMetric(relativeTo: .body) private var iconSide: CGFloat = 72

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: iconSide + 16), spacing: 16)], spacing: 20) {
                    ForEach(AppIcon.allCases) { icon in
                        Button { choose(icon) } label: { cell(icon) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(icon.title))
                            .accessibilityAddTraits(icon == selection ? .isSelected : [])
                    }
                }
                .padding()
            }
            .navigationTitle("App Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .alert(error ?? "", isPresented: Binding { error != nil } set: { if !$0 { error = nil } }) {
                Button("OK") {}
            }
        }
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func cell(_ icon: AppIcon) -> some View {
        VStack(spacing: 8) {
            Image(icon.preview)
                .resizable()
                .scaledToFit()
                .frame(width: iconSide, height: iconSide)
                // Home screen icon shape.
                .clipShape(.rect(cornerRadius: iconSide * 0.225, style: .continuous))
                .padding(3)
                .overlay {
                    RoundedRectangle(cornerRadius: iconSide * 0.225 + 3, style: .continuous)
                        .strokeBorder(icon == selection ? Color.accentColor : .clear, lineWidth: 2.5)
                }
            Text(icon.title)
                .font(.footnote)
                .foregroundStyle(icon == selection ? .primary : .secondary)
        }
    }

    private func choose(_ icon: AppIcon) {
        guard icon != selection else { return }
        let previous = selection
        selection = icon
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(icon.alternateName)
            } catch {
                selection = previous
                self.error = error.localizedDescription
            }
        }
    }
}

#Preview {
    AppIconPicker()
}
