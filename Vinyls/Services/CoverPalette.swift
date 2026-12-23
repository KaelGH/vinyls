import CoreGraphics
import Foundation
import ImageIO

/// Extracts the dominant, vivid colors of a cover (used when an edition is "Splatter"
/// or "Colored" without naming its colors). Works on a 48×48 thumbnail (~2 300 pixels).
///
/// Result, most prominent first:
/// 1. one color per significant hue family, weighted towards bright and saturated pixels;
/// 2. a "highlight" — the average of the brightest saturated pixels — so a single-hue cover
///    (flames, neon…) still yields a second, lighter tone for the splatter.
nonisolated enum CoverPalette {
    static func colors(from imageData: Data, maxCount: Int = 4) -> [RGBColor] {
        guard let pixels = rgbPixels(imageData, side: 48) else { return [] }

        struct Accumulator {
            var weight = 0.0, r = 0.0, g = 0.0, b = 0.0
            mutating func add(_ p: Pixel, _ w: Double) { weight += w; r += p.r * w; g += p.g * w; b += p.b * w }
            var color: RGBColor { RGBColor(r / weight, g / weight, b / weight) }
        }

        var hues = [Accumulator](repeating: Accumulator(), count: 12)
        var chromatic: [Pixel] = []
        for pixel in pixels where pixel.saturation >= 0.25 && pixel.value >= 0.15 {
            // Bright, saturated pixels define what the eye remembers of a cover.
            hues[Int(pixel.hue * 12) % 12].add(pixel, pixel.saturation * pixel.value * pixel.value)
            chromatic.append(pixel)
        }

        let total = hues.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return [] }

        var palette = hues
            .filter { $0.weight / total > 0.08 }
            .sorted { $0.weight > $1.weight }
            .prefix(maxCount - 1)
            .map { $0.color.normalized(target: 0.92) }

        // Highlight: brightest 15 % of the chromatic pixels.
        let highlights = chromatic.sorted { $0.value > $1.value }.prefix(max(1, chromatic.count * 15 / 100))
        var highlight = Accumulator()
        highlights.forEach { highlight.add($0, 1) }
        let highlightColor = highlight.color.normalized(target: 1)
        if palette.allSatisfy({ $0.distance(to: highlightColor) > 0.2 }) {
            palette.append(highlightColor)
        }
        return palette
    }

    // MARK: Pixels

    struct Pixel {
        let r, g, b: Double
        var value: Double { max(r, g, b) }
        var saturation: Double { value == 0 ? 0 : (value - min(r, g, b)) / value }
        var hue: Double {
            let maxC = value, delta = maxC - min(r, g, b)
            guard delta > 0 else { return 0 }
            var h = maxC == r ? (g - b) / delta : maxC == g ? 2 + (b - r) / delta : 4 + (r - g) / delta
            h /= 6
            return h < 0 ? h + 1 : h
        }
    }

    private static func rgbPixels(_ data: Data, side: Int) -> [Pixel]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: side,
              ] as CFDictionary)
        else { return nil }

        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return stride(from: 0, to: bytes.count, by: 4).map {
            Pixel(r: Double(bytes[$0]) / 255, g: Double(bytes[$0 + 1]) / 255, b: Double(bytes[$0 + 2]) / 255)
        }
    }
}
