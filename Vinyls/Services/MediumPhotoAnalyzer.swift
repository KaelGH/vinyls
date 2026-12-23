import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reads a "Medium" photo from the Cover Art Archive (a centered scan of a vinyl side) and extracts:
/// - the **label**: the central circle (≈ 34 % of the diameter, like the Figma sticker), as a small JPEG;
/// - the **look** of the pressing, measured only on the groove ring (45–92 % of the radius),
///   so the label in the middle and the scan background around are ignored.
///
/// No machine learning: plain pixel statistics on a ~512 px decode, a few milliseconds per photo.
nonisolated enum MediumPhotoAnalyzer {
    struct Result: Sendable, Equatable {
        /// Label crop, JPEG ~160 px.
        var label: Data?
        /// Disc look deduced from the groove ring; `nil` when the photo isn't usable.
        var look: Disc?
    }

    static let labelRatio = 0.34
    private static let ring = 0.45...0.92

    static func analyze(_ data: Data) -> Result {
        guard let image = decode(data, maxPixelSize: 512) else { return Result() }
        let width = image.width, height = image.height
        // A disc scan is square-ish; anything else (sleeve photo, angled shot) is skipped.
        let aspect = Double(width) / Double(height)
        guard (0.85...1.18).contains(aspect) else { return Result() }

        return Result(label: labelCrop(of: image), look: look(of: image))
    }

    // MARK: Label

    private static func labelCrop(of image: CGImage) -> Data? {
        let side = Double(min(image.width, image.height)) * labelRatio
        let rect = CGRect(
            x: (Double(image.width) - side) / 2,
            y: (Double(image.height) - side) / 2,
            width: side, height: side
        ).integral
        guard let crop = image.cropping(to: rect) else { return nil }
        return jpeg(crop, maxPixelSize: 160)
    }

    // MARK: Color

    private struct Pixel {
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
        var isColored: Bool { saturation > 0.3 && value > 0.22 }
    }

    private static func look(of image: CGImage) -> Disc? {
        let pixels = ringPixels(of: image)
        guard pixels.count > 200 else { return nil }

        let colored = pixels.filter(\.isColored)
        let neutral = pixels.filter { !$0.isColored }
        let coloredShare = Double(colored.count) / Double(pixels.count)
        // Median, not mean: specular highlights on black vinyl must not lighten it.
        let neutralMedian = median(neutral.map(\.value))
        let neutralIsDark = neutralMedian < 0.3
        let neutralColor = average(neutral).normalized(target: max(neutralMedian, 0.85))

        guard coloredShare > 0.15 else {
            // Black, or white / grey / clear.
            return neutralIsDark ? .standard : Disc(color: neutralColor)
        }

        // Hue families (12 sectors of 30°).
        var families = [[Pixel]](repeating: [], count: 12)
        for pixel in colored { families[Int(pixel.hue * 12) % 12].append(pixel) }
        let ranked = families.indices.sorted { families[$0].count > families[$1].count }
        let main = ranked[0]
        let mainColor = average(families[main]).normalized(target: 0.92)

        if coloredShare < 0.6 {
            // Colored blobs on a black / white base → splatter.
            return Disc(color: neutralIsDark ? nil : neutralColor, splatter: mainColor)
        }

        // Second, clearly different hue family well represented → two-color splatter.
        if let second = ranked.dropFirst().first(where: { circularDistance($0, main) >= 2 }),
           Double(families[second].count) / Double(colored.count) > 0.2 {
            return Disc(color: mainColor, splatter: average(families[second]).normalized(target: 0.95))
        }
        return Disc(color: mainColor)
    }

    private static func ringPixels(of image: CGImage) -> [Pixel] {
        let side = 160
        guard let bytes = rgba(image, width: side, height: side) else { return [] }
        let center = Double(side) / 2, radius = center * 0.97
        var result: [Pixel] = []
        result.reserveCapacity(side * side / 2)
        for y in 0..<side {
            for x in 0..<side {
                let distance = ((Double(x) + 0.5 - center).magnitudeSquared + (Double(y) + 0.5 - center).magnitudeSquared)
                    .squareRoot() / radius
                guard ring.contains(distance) else { continue }
                let index = (y * side + x) * 4
                result.append(Pixel(r: Double(bytes[index]) / 255, g: Double(bytes[index + 1]) / 255, b: Double(bytes[index + 2]) / 255))
            }
        }
        return result
    }

    // MARK: Helpers

    private static func circularDistance(_ a: Int, _ b: Int) -> Int {
        let d = abs(a - b) % 12
        return min(d, 12 - d)
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.sorted()[values.count / 2]
    }

    private static func average(_ pixels: [Pixel]) -> RGBColor {
        guard !pixels.isEmpty else { return RGBColor(0, 0, 0) }
        let n = Double(pixels.count)
        return RGBColor(
            pixels.reduce(0) { $0 + $1.r } / n,
            pixels.reduce(0) { $0 + $1.g } / n,
            pixels.reduce(0) { $0 + $1.b } / n
        )
    }

    private static func decode(_ data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary)
    }

    private static func rgba(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? bytes : nil
    }

    private static func jpeg(_ image: CGImage, maxPixelSize: Int) -> Data? {
        var source = image
        if max(image.width, image.height) > maxPixelSize,
           let context = CGContext(
               data: nil, width: maxPixelSize, height: maxPixelSize, bitsPerComponent: 8, bytesPerRow: 0,
               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
           ) {
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: maxPixelSize, height: maxPixelSize))
            source = context.makeImage() ?? image
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, source, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

extension RGBColor {
    /// Brings the brightest channel to `target` (averaging and scanning darken colors).
    nonisolated func normalized(target: Double) -> RGBColor {
        let maxC = max(red, green, blue)
        guard maxC > 0 else { return self }
        let gain = target / maxC
        return RGBColor(min(red * gain, 1), min(green * gain, 1), min(blue * gain, 1))
    }
}

/// Which Medium photo goes on which disc: comments like "side A", "disc 2 side C", "B".
nonisolated enum MediumPhotoSelector {
    static func photos(for discCount: Int, from images: [CAAImage]) -> [CAAImage?] {
        let mediums = images.filter(\.isMedium)
        guard !mediums.isEmpty else { return Array(repeating: nil, count: discCount) }

        let sided: [(image: CAAImage, disc: Int?, firstSide: Bool)] = mediums.map { image in
            guard let offset = sideOffset(image.comment) else { return (image, nil, true) }
            return (image, offset / 2, offset % 2 == 0)
        }
        return (0..<discCount).map { disc in
            sided.first { $0.disc == disc && $0.firstSide }?.image
                ?? sided.first { $0.disc == disc }?.image
                ?? (sided.allSatisfy { $0.disc == nil } && disc < sided.count ? sided[disc].image : nil)
                ?? mediums.first // same label design on every disc is the common case
        }
    }

    /// "side A" → 0, "side B" → 1, "side C" → 2…
    static func sideOffset(_ comment: String?) -> Int? {
        guard let comment = comment?.lowercased() else { return nil }
        let pattern = /(?:side|face|seite)\s*([a-h])\b|\b([a-h])[\s-]*side\b|^\s*([a-h])\s*$/
        guard let match = comment.firstMatch(of: pattern),
              let letter = match.1 ?? match.2 ?? match.3,
              let ascii = letter.first?.asciiValue
        else { return nil }
        return Int(ascii - Character("a").asciiValue!)
    }
}
