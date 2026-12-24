import SwiftUI

/// A vinyl record, from the Figma "Vinyl" component: groove texture → pressing color (+ splatter) →
/// label (real label, cover or blank sticker).
/// Everything is flattened with `drawingGroup()` so blend modes stay inside the disc and render on the GPU.
struct VinylDisc: View {
    let disc: Disc
    /// Image printed on the center label. `nil` draws a blank (or colored) sticker.
    var label: Image?
    /// Color of the blank sticker; `nil` tints it with the disc color.
    var labelColor: RGBColor? = nil
    /// Alternates the splatter pattern so stacked discs don't look identical.
    var variant = 0
    var diameter: CGFloat = 94

    /// How opaque the groove ring of a translucent pressing is.
    /// Same value over another disc or over the background, so every clear pressing looks alike.
    static let translucentOpacity = 0.8
    /// How strongly the pressing color is added over the groove texture.
    static let colorStrength = 0.8

    private var isColored: Bool { disc.color != nil || disc.splatter != nil }

    var body: some View {
        let size = diameter
        ZStack {
            // Groove ring: groove texture, tinted by the color map (background + splatter) added on top.
            // Flattened on its own so a translucent pressing can let the disc behind (and its label) show through.
            ZStack {
                Image(.vinylTexture)
                    .resizable()

                if isColored {
                    ZStack {
                        Circle().fill(disc.color?.swiftUIColor ?? .black)
                        if let splatter = disc.splatter {
                            Circle()
                                .fill(splatter.swiftUIColor)
                                .mask {
                                    Image(variant.isMultiple(of: 2) ? .vinylSplatter : .vinylSplatterAlt)
                                        .resizable()
                                        .rotationEffect(.degrees(Double(variant) * 137))
                                }
                        }
                    }
                    .compositingGroup()
                    .opacity(Self.colorStrength)
                    .blendMode(.plusLighter)
                }
            }
            .mask(Ring(innerRatio: 16 / 47).fill(style: FillStyle(eoFill: true)))
            .compositingGroup()
            .opacity(disc.isTranslucent ? Self.translucentOpacity : 1)

            RecordLabel(image: label, tint: labelColor ?? disc.color)
                .frame(width: size * 32 / 94, height: size * 32 / 94)
        }
        .frame(width: size, height: size)
        .mask(Ring(innerRatio: 1.5 / 47).fill(style: FillStyle(eoFill: true)))
        .drawingGroup()
        .shadow(color: .black.opacity(0.2), radius: 0.25, x: 0.5, y: 0.2)
    }
}

/// Center label: the album cover in a circle, or a blank sticker tinted with the disc color.
private struct RecordLabel: View {
    let image: Image?
    let tint: RGBColor?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if let image {
                // Fills the label's square whatever the image's proportions, then rounds it.
                Color.clear.overlay { image.resizable().scaledToFill() }.clipShape(.circle)
            } else {
                Circle().fill(blankColor)
            }
            // Embossed edges of the paper label and of the spindle area.
            Circle().fill(Color.white.opacity(0.01).shadow(.inner(color: .black.opacity(0.2), radius: 0.5)))
            Circle()
                .fill(Color.black.opacity(0.01).shadow(.inner(color: .black.opacity(0.2), radius: 0.5)))
                .scaleEffect(12 / 32)
        }
    }

    private var blankColor: Color {
        if let tint { return tint.swiftUIColor }
        return colorScheme == .dark ? Color(white: 0.92) : Color(white: 0.16)
    }
}

/// A disc with a centered hole; fill with `eoFill` to punch the hole.
nonisolated struct Ring: Shape {
    /// Hole radius relative to the outer radius.
    var innerRatio: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: rect)
        let inset = rect.width * (1 - innerRatio) / 2
        path.addEllipse(in: rect.insetBy(dx: inset, dy: inset))
        return path
    }
}

extension RGBColor {
    var swiftUIColor: Color {
        Color(isDisplayP3 == true ? .displayP3 : .sRGB, red: red, green: green, blue: blue)
    }
}

#Preview("Vinyl variants", traits: .sizeThatFitsLayout) {
    HStack {
        VinylDisc(disc: .standard)
        VinylDisc(disc: Disc(color: RGBColor(hex: 0x30B94A)), label: Image(systemName: "music.note"))
        VinylDisc(disc: Disc(color: RGBColor(hex: 0xF21E1D), splatter: RGBColor(hex: 0xD9D31D)))
        VinylDisc(disc: Disc(color: RGBColor(hex: 0xF04BDE), isTranslucent: true))
    }
    .padding()
}
