import CoreGraphics
import CoreImage
import CoreText
import CoreVideo
import Foundation

/// Pictures Kelvin draws itself: a colour chart that stands in for a camera in tests and
/// screenshots, and the card the virtual camera shows while the app isn't feeding it.
public enum Artwork {
    /// sRGB values of the classic 24-patch colour chart, row by row from the top-left.
    public static let chartPatches: [(UInt8, UInt8, UInt8)] = [
        (115, 82, 68), (194, 150, 130), (98, 122, 157), (87, 108, 67), (133, 128, 177), (103, 189, 170),
        (214, 126, 44), (80, 91, 166), (193, 90, 99), (94, 60, 108), (157, 188, 64), (224, 163, 46),
        (56, 61, 150), (70, 148, 73), (175, 54, 60), (231, 199, 31), (187, 86, 149), (8, 133, 161),
        (243, 243, 242), (200, 200, 200), (160, 160, 160), (122, 122, 121), (85, 85, 85), (52, 52, 52),
    ]

    /// A 6x4 colour chart filling the whole picture, so every patch's position is known exactly.
    public static func colorChart(width: Int = 1920, height: Int = 1440) -> CIImage {
        let image = draw(width: width, height: height) { ctx in
            ctx.setFillColor(CGColor(srgbRed: 0.09, green: 0.09, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let cell = CGSize(width: Double(width) / 6, height: Double(height) / 4)
            let gap = min(cell.width, cell.height) * 0.06
            for (i, patch) in chartPatches.enumerated() {
                let column = i % 6, row = i / 6
                // CoreGraphics counts rows from the bottom.
                let rect = CGRect(x: Double(column) * cell.width, y: Double(3 - row) * cell.height,
                                  width: cell.width, height: cell.height).insetBy(dx: gap, dy: gap)
                ctx.setFillColor(CGColor(srgbRed: Double(patch.0) / 255, green: Double(patch.1) / 255, blue: Double(patch.2) / 255, alpha: 1))
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: gap, cornerHeight: gap, transform: nil))
                ctx.fillPath()
            }
        }
        return CIImage(cgImage: image)
    }

    /// The patch a normalised top-left point falls in, if it's inside one (not in a gap).
    public static func chartPatch(at point: CGPoint) -> (UInt8, UInt8, UInt8)? {
        let column = Int(point.x * 6), row = Int(point.y * 4)
        guard (0..<6).contains(column), (0..<4).contains(row) else { return nil }
        return chartPatches[row * 6 + column]
    }

    /// The standby card, drawn straight into a BGRA pixel buffer for the camera extension.
    public static func standbyCard(into buffer: CVPixelBuffer, title: String, message: String) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        drawStandbyCard(in: ctx, size: CGSize(width: width, height: height), title: title, message: message)
    }

    public static func standbyCard(width: Int, height: Int, title: String, message: String) -> CGImage {
        draw(width: width, height: height) { drawStandbyCard(in: $0, size: CGSize(width: width, height: height), title: title, message: message) }
    }

    private static func drawStandbyCard(in ctx: CGContext, size: CGSize, title: String, message: String) {
        // The app's neutral graphite, with the white-balance ramp as a thin accent line.
        ctx.setFillColor(CGColor(srgbRed: 0.118, green: 0.122, blue: 0.133, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))

        let unit = size.height / 1080
        let rampWidth = 220 * unit, rampHeight = 6 * unit
        let rampRect = CGRect(x: (size.width - rampWidth) / 2, y: size.height / 2 + 70 * unit, width: rampWidth, height: rampHeight)
        let colors = [
            CGColor(srgbRed: 0.24, green: 0.608, blue: 1, alpha: 1),
            CGColor(srgbRed: 0.925, green: 0.914, blue: 0.886, alpha: 1),
            CGColor(srgbRed: 1, green: 0.624, blue: 0.18, alpha: 1),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: nil) {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: rampRect, cornerWidth: rampHeight / 2, cornerHeight: rampHeight / 2, transform: nil))
            ctx.clip()
            ctx.drawLinearGradient(gradient, start: CGPoint(x: rampRect.minX, y: 0), end: CGPoint(x: rampRect.maxX, y: 0), options: [])
            ctx.restoreGState()
        }

        drawCentered(title, in: ctx, size: size, y: size.height / 2 + 10 * unit, fontSize: 56 * unit, weight: .semibold,
                     color: CGColor(srgbRed: 0.925, green: 0.914, blue: 0.886, alpha: 1))
        drawCentered(message, in: ctx, size: size, y: size.height / 2 - 50 * unit, fontSize: 28 * unit, weight: .regular,
                     color: CGColor(srgbRed: 0.56, green: 0.565, blue: 0.59, alpha: 1))
    }

    private static func drawCentered(_ text: String, in ctx: CGContext, size: CGSize, y: CGFloat, fontSize: CGFloat,
                                     weight: CTFont.Weight, color: CGColor) {
        let font = CTFont.system(size: fontSize, weight: weight)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.textPosition = CGPoint(x: (size.width - bounds.width) / 2 - bounds.minX, y: y)
        CTLineDraw(line, ctx)
    }

    private static func draw(width: Int, height: Int, _ body: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        body(ctx)
        return ctx.makeImage()!
    }
}

private extension CTFont {
    enum Weight { case regular, semibold }

    static func system(size: CGFloat, weight: Weight) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        guard weight == .semibold else { return base }
        let traits: [CFString: Any] = [kCTFontWeightTrait: 0.3]
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base),
                                                                  [kCTFontTraitsAttribute: traits] as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }
}
