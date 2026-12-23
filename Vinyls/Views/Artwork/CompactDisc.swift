import SwiftUI

/// A compact disc drawn with native gradients (no bitmap): iridescent data side and
/// transparent hub. CDs are pressed in clear polycarbonate with a metal layer, so unlike vinyls
/// they are never colored or translucent: always silver.
struct CompactDisc: View {

    private static let iridescence = AngularGradient(
        colors: [
            Color(white: 0.86), Color(red: 0.80, green: 0.86, blue: 0.95), Color(white: 0.95),
            Color(red: 0.95, green: 0.86, blue: 0.80), Color(white: 0.80), Color(red: 0.84, green: 0.95, blue: 0.86),
            Color(white: 0.93), Color(red: 0.92, green: 0.82, blue: 0.95), Color(white: 0.86),
        ],
        center: .center
    )

    var body: some View {
        ZStack {
            Circle().fill(Self.iridescence)
            // Clear hub around the hole.
            Circle()
                .fill(Color.white.opacity(0.35))
                .stroke(Color.black.opacity(0.08), lineWidth: 0.5)
                .scaleEffect(0.34)
            Circle()
                .stroke(Color.black.opacity(0.1), lineWidth: 0.5)
                .padding(0.25)
        }
        .mask(Ring(innerRatio: 0.12).fill(style: FillStyle(eoFill: true)))
        .drawingGroup()
        .shadow(color: .black.opacity(0.2), radius: 0.25, x: 0.5, y: 0.2)
        .aspectRatio(1, contentMode: .fit)
    }
}

#Preview(traits: .sizeThatFitsLayout) {
    CompactDisc()
        .frame(height: 94)
    .padding()
}
