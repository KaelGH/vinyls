import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// What a guided photo frames: a square cover or a round label.
nonisolated enum PhotoFrame: Hashable, Identifiable, Sendable {
    case cover, label
    var id: Self { self }
}

/// Crops a photo taken with `GuidedCamera` to what was inside its guide, then snaps it to the
/// record's real edges when they can be found near the guide:
/// - **cover**: Vision's rectangle detection, then a perspective correction (a sleeve shot a bit
///   askew comes out square and straight);
/// - **label**: the label's circle, found along rays cast from the guide's center (the strongest
///   brightness edge near the guide's radius) and fitted by least squares.
/// When nothing convincing is found, the guide's own square is kept.
nonisolated enum FrameCropper {
    struct Output: Sendable, Equatable {
        var jpeg: Data
        /// Whether the crop follows edges found in the photo (otherwise: the guide's square).
        var snapped: Bool
    }

    /// Four corners, in top-left-origin image pixels.
    struct Quad: Equatable {
        var topLeft, topRight, bottomRight, bottomLeft: CGPoint

        var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }
        var center: CGPoint {
            CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
        }
        /// Shoelace formula.
        var area: CGFloat {
            let points = corners
            var sum: CGFloat = 0
            for index in points.indices {
                let a = points[index], b = points[(index + 1) % points.count]
                sum += a.x * b.y - b.x * a.y
            }
            return abs(sum) / 2
        }
    }

    struct Circle: Equatable {
        var center: CGPoint
        var radius: CGFloat
    }

    static let outputSize = 600

    /// `guide`: the guide's rect in the camera view, of size `viewSize`, which shows the photo
    /// aspect-filled (like the preview layer).
    static func process(_ data: Data, guide: CGRect, viewSize: CGSize, frame: PhotoFrame) -> Output? {
        guard let image = uprightImage(data, maxPixelSize: 2400) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let guideInImage = squareInside(imageRect(for: guide, viewSize: viewSize, imageSize: bounds.size), bounds: bounds)

        var result: CGImage?
        var snapped = false
        switch frame {
        case .cover:
            if let quad = detectCover(in: image, guide: guideInImage), let corrected = perspectiveCorrected(image, quad: quad) {
                result = corrected
                snapped = true
            }
        case .label:
            if let circle = detectLabel(in: image, guide: guideInImage) {
                // Slightly inside the edge, so no vinyl shows around the label.
                let radius = circle.radius * 0.98
                let square = CGRect(x: circle.center.x - radius, y: circle.center.y - radius, width: radius * 2, height: radius * 2)
                result = image.cropping(to: squareInside(square, bounds: bounds).integral)
                snapped = result != nil
            }
        }
        if result == nil { result = image.cropping(to: guideInImage.integral) }
        guard let result, let jpeg = jpeg(result, side: outputSize) else { return nil }
        return Output(jpeg: jpeg, snapped: snapped)
    }

    // MARK: Geometry

    /// The rect of the image under `rect` of a view showing it aspect-filled and centered.
    static func imageRect(for rect: CGRect, viewSize: CGSize, imageSize: CGSize) -> CGRect {
        guard viewSize.width > 0, viewSize.height > 0 else { return .zero }
        let scale = max(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let offsetX = (viewSize.width - imageSize.width * scale) / 2
        let offsetY = (viewSize.height - imageSize.height * scale) / 2
        return CGRect(
            x: (rect.minX - offsetX) / scale,
            y: (rect.minY - offsetY) / scale,
            width: rect.width / scale,
            height: rect.height / scale
        )
    }

    /// `rect` made square (its shorter side) and moved, or shrunk, to fit in `bounds`.
    static func squareInside(_ rect: CGRect, bounds: CGRect) -> CGRect {
        let side = min(rect.width, rect.height, bounds.width, bounds.height)
        var x = rect.midX - side / 2, y = rect.midY - side / 2
        x = min(max(x, bounds.minX), bounds.maxX - side)
        y = min(max(y, bounds.minY), bounds.maxY - side)
        return CGRect(x: x, y: y, width: side, height: side)
    }

    // MARK: Cover

    /// The sleeve's four corners near `guide` (image pixels), or `nil`.
    static func detectCover(in image: CGImage, guide: CGRect) -> Quad? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let region = guide.insetBy(dx: -guide.width * 0.2, dy: -guide.height * 0.2).intersection(bounds).integral
        guard let crop = image.cropping(to: region) else { return nil }

        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.7
        request.maximumAspectRatio = 1
        request.minimumSize = 0.4
        request.quadratureTolerance = 25
        request.minimumConfidence = 0.5
        request.maximumObservations = 8
        try? VNImageRequestHandler(cgImage: crop).perform([request])

        // Vision: normalized, bottom-left origin, relative to the crop.
        let width = CGFloat(crop.width), height = CGFloat(crop.height)
        func point(_ p: CGPoint) -> CGPoint {
            CGPoint(x: region.minX + p.x * width, y: region.minY + (1 - p.y) * height)
        }
        let guideArea = guide.width * guide.height
        let guideCenter = CGPoint(x: guide.midX, y: guide.midY)
        return (request.results ?? [])
            .map { Quad(topLeft: point($0.topLeft), topRight: point($0.topRight),
                        bottomRight: point($0.bottomRight), bottomLeft: point($0.bottomLeft)) }
            .filter { quad in
                // About the guide's size, and around it: not a sticker on the sleeve nor the table.
                (guideArea * 0.45...guideArea * 1.7).contains(quad.area)
                    && hypot(quad.center.x - guideCenter.x, quad.center.y - guideCenter.y) < guide.width * 0.25
            }
            .max { $0.area < $1.area }
    }

    static func perspectiveCorrected(_ image: CGImage, quad: Quad) -> CGImage? {
        let height = CGFloat(image.height)
        // Core Image: bottom-left origin.
        func flipped(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: height - p.y) }
        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = CIImage(cgImage: image)
        filter.topLeft = flipped(quad.topLeft)
        filter.topRight = flipped(quad.topRight)
        filter.bottomRight = flipped(quad.bottomRight)
        filter.bottomLeft = flipped(quad.bottomLeft)
        guard let output = filter.outputImage, output.extent.width > 0, output.extent.height > 0 else { return nil }
        let side = CGFloat(outputSize)
        let square = output
            .transformed(by: CGAffineTransform(translationX: -output.extent.minX, y: -output.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: side / output.extent.width, y: side / output.extent.height))
        return CIContext().createCGImage(square, from: CGRect(x: 0, y: 0, width: side, height: side))
    }

    // MARK: Label

    /// The label's circle near `guide` (image pixels), or `nil`.
    static func detectLabel(in image: CGImage, guide: CGRect) -> Circle? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let region = guide.insetBy(dx: -guide.width * 0.3, dy: -guide.height * 0.3).intersection(bounds).integral
        guard let crop = image.cropping(to: region) else { return nil }

        // Analyzed on a small grayscale copy: a few milliseconds.
        let scale = 360 / max(region.width, region.height)
        let width = max(Int(region.width * scale), 1), height = max(Int(region.height * scale), 1)
        guard let gray = grayscale(crop, width: width, height: height) else { return nil }

        let centerX = (guide.midX - region.minX) * scale, centerY = (guide.midY - region.minY) * scale
        let guideRadius = guide.width / 2 * scale
        let minRadius = Int(guideRadius * 0.6), maxRadius = Int(guideRadius * 1.3)

        func luminance(_ x: CGFloat, _ y: CGFloat) -> Double? {
            let px = Int(x.rounded()), py = Int(y.rounded())
            guard px >= 0, py >= 0, px < width, py < height else { return nil }
            return Double(gray[py * width + px])
        }

        // Along each ray, the strongest brightness step (averaged over 3 px on each side).
        let rays = 120
        var points: [CGPoint] = []
        for ray in 0..<rays {
            let angle = Double(ray) / Double(rays) * 2 * .pi
            let dx = CGFloat(cos(angle)), dy = CGFloat(sin(angle))
            let radii = Array((minRadius - 3)...(maxRadius + 3))
            let profile = radii.map { luminance(centerX + dx * CGFloat($0), centerY + dy * CGFloat($0)) }
            var best = 0.0, bestRadius: Int?
            for k in 3..<(profile.count - 3) {
                let window = profile[(k - 3)...(k + 3)].compactMap { $0 }
                guard window.count == 7 else { continue }
                let step = abs(window[4...6].reduce(0, +) - window[0...2].reduce(0, +)) / 3
                if step > best { best = step; bestRadius = radii[k] }
            }
            if best > 18, let bestRadius {
                points.append(CGPoint(x: centerX + dx * CGFloat(bestRadius), y: centerY + dy * CGFloat(bestRadius)))
            }
        }
        guard points.count >= rays / 2, var circle = fitCircle(points) else { return nil }

        // Drop the rays that caught something else (printing on the label, a reflection), refit.
        var inliers = points
        for _ in 0..<3 {
            let current = circle
            inliers = points.filter {
                abs(hypot($0.x - current.center.x, $0.y - current.center.y) - current.radius) < max(2, current.radius * 0.04)
            }
            guard inliers.count >= 3, let refit = fitCircle(inliers) else { return nil }
            circle = refit
        }
        guard Double(inliers.count) >= Double(rays) * 0.45,
              (guideRadius * 0.6...guideRadius * 1.3).contains(circle.radius),
              hypot(circle.center.x - centerX, circle.center.y - centerY) < guideRadius * 0.35
        else { return nil }

        return Circle(
            center: CGPoint(x: region.minX + circle.center.x / scale, y: region.minY + circle.center.y / scale),
            radius: circle.radius / scale
        )
    }

    /// Algebraic least-squares circle (Kåsa), on points centered on their mean for stability.
    static func fitCircle(_ points: [CGPoint]) -> Circle? {
        guard points.count >= 3 else { return nil }
        let n = Double(points.count)
        let meanX = points.map { Double($0.x) }.reduce(0, +) / n
        let meanY = points.map { Double($0.y) }.reduce(0, +) / n
        var sxx = 0.0, syy = 0.0, sxy = 0.0, sx = 0.0, sy = 0.0, sz = 0.0, sxz = 0.0, syz = 0.0
        for point in points {
            let x = Double(point.x) - meanX, y = Double(point.y) - meanY, z = x * x + y * y
            sxx += x * x; syy += y * y; sxy += x * y
            sx += x; sy += y; sz += z; sxz += x * z; syz += y * z
        }
        // [sxx sxy sx; sxy syy sy; sx sy n] · [D E F] = -[sxz syz sz]
        let m = [[sxx, sxy, sx], [sxy, syy, sy], [sx, sy, n]]
        let b = [-sxz, -syz, -sz]
        func det(_ a: [[Double]]) -> Double {
            a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1])
                - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
                + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
        }
        let d = det(m)
        guard abs(d) > 1e-9 else { return nil }
        func replaced(_ column: Int) -> [[Double]] {
            m.enumerated().map { row, values in
                values.enumerated().map { $0.offset == column ? b[row] : $0.element }
            }
        }
        let dCoef = det(replaced(0)) / d, eCoef = det(replaced(1)) / d, fCoef = det(replaced(2)) / d
        let cx = -dCoef / 2, cy = -eCoef / 2
        let squared = cx * cx + cy * cy - fCoef
        guard squared > 0 else { return nil }
        return Circle(center: CGPoint(x: cx + meanX, y: cy + meanY), radius: sqrt(squared))
    }

    // MARK: Pixels

    /// The photo decoded upright (EXIF orientation applied), at most `maxPixelSize` on its longer side.
    static func uprightImage(_ data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// 8-bit luminance, row 0 at the top.
    private static func grayscale(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// `image` drawn as a `side` × `side` JPEG.
    private static func jpeg(_ image: CGImage, side: Int) -> Data? {
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let square = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, square, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
