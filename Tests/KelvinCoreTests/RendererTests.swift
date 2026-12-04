import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import KelvinCore

/// Renders on the GPU and reads pixels back, so these check what apps would actually receive.
@Suite("Frame renderer")
struct RendererTests {
    let renderer = FrameRenderer()
    /// A 4:3 chart, like most webcam sensors.
    let chart = Artwork.colorChart(width: 1920, height: 1440)

    private func pixel(_ image: CGImage, at point: CGPoint) -> (Int, Int, Int) {
        let x = Int(point.x * Double(image.width)), y = Int(point.y * Double(image.height))
        var bytes = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    private func matches(_ a: (Int, Int, Int), _ b: (UInt8, UInt8, UInt8), tolerance: Int = 6) -> Bool {
        abs(a.0 - Int(b.0)) <= tolerance && abs(a.1 - Int(b.1)) <= tolerance && abs(a.2 - Int(b.2)) <= tolerance
    }

    private func render(_ source: CIImage, _ adjustments: Adjustments = .neutral, _ framing: Framing = .standard) throws -> CGImage {
        try #require(renderer.cgImage(from: source, adjustments: adjustments, framing: framing))
    }

    @Test("Output is always exactly 1920x1080")
    func outputSize() throws {
        for framing in [Framing(), Framing(zoom: 2.7, center: CGPoint(x: 0.1, y: 0.9)), Framing(zoom: 4, mirrored: true)] {
            #expect(renderer.image(from: chart, adjustments: .neutral, framing: framing).extent == CGRect(x: 0, y: 0, width: 1920, height: 1080))
            let image = try render(chart, .neutral, framing)
            #expect(image.width == 1920 && image.height == 1080)
        }
    }

    @Test("At 1x a 4:3 camera fills the width, losing a strip top and bottom")
    func oneTimes() throws {
        let image = try render(chart)
        // Output (0.25, 0.3) is source (0.25, 0.125 + 0.3 * 0.75): row 1, column 1.
        #expect(matches(pixel(image, at: CGPoint(x: 0.25, y: 0.3)), Artwork.chartPatches[7]))
    }

    @Test("Zooming in on a patch fills the centre of the frame with it")
    func zoomedOnPatch() throws {
        let patchCentre = CGPoint(x: 2.5 / 6, y: 1.5 / 4) // row 1, column 2
        let image = try render(chart, .neutral, Framing(zoom: 4, center: patchCentre))
        #expect(matches(pixel(image, at: CGPoint(x: 0.5, y: 0.5)), Artwork.chartPatches[8]))
        #expect(matches(pixel(image, at: CGPoint(x: 0.4, y: 0.4)), Artwork.chartPatches[8]))
    }

    @Test("Mirroring flips the output left to right")
    func mirroring() throws {
        let image = try render(chart, .neutral, Framing(mirrored: true))
        // Output x 0.25 now shows source x 0.75: row 1, column 4.
        #expect(matches(pixel(image, at: CGPoint(x: 0.25, y: 0.3)), Artwork.chartPatches[10]))
    }

    private var grey: CIImage {
        CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    @Test("A neutral look leaves the picture alone")
    func neutral() throws {
        let p = pixel(try render(grey), at: CGPoint(x: 0.5, y: 0.5))
        #expect(abs(p.0 - 128) <= 3 && abs(p.1 - 128) <= 3 && abs(p.2 - 128) <= 3)
    }

    @Test("Higher temperature is warmer, lower is cooler")
    func temperature() throws {
        var warm = Adjustments(), cool = Adjustments()
        warm.temperature = 9000
        cool.temperature = 4000
        let w = pixel(try render(grey, warm), at: CGPoint(x: 0.5, y: 0.5))
        let c = pixel(try render(grey, cool), at: CGPoint(x: 0.5, y: 0.5))
        #expect(w.0 > w.2 + 10)
        #expect(c.2 > c.0 + 10)
    }

    @Test("Exposure brightens and darkens")
    func exposure() throws {
        var up = Adjustments(), down = Adjustments()
        up.exposure = 1
        down.exposure = -1
        #expect(pixel(try render(grey, up), at: CGPoint(x: 0.5, y: 0.5)).1 > 150)
        #expect(pixel(try render(grey, down), at: CGPoint(x: 0.5, y: 0.5)).1 < 105)
    }

    @Test("Saturation -100 removes colour")
    func desaturate() throws {
        var a = Adjustments()
        a.saturation = -1
        let p = pixel(try render(chart, a, Framing(zoom: 4, center: CGPoint(x: 2.5 / 6, y: 1.5 / 4))), at: CGPoint(x: 0.5, y: 0.5))
        #expect(abs(p.0 - p.1) <= 3 && abs(p.1 - p.2) <= 3)
    }

    @Test("Rendering into a pixel buffer produces a tagged 1080p BGRA frame")
    func pixelBuffer() throws {
        let buffer = try #require(renderer.render(chart, adjustments: .neutral, framing: .standard))
        #expect(CVPixelBufferGetWidth(buffer) == 1920)
        #expect(CVPixelBufferGetHeight(buffer) == 1080)
        #expect(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA)
        #expect(CVPixelBufferGetIOSurface(buffer) != nil)
        let primaries = CVBufferCopyAttachment(buffer, kCVImageBufferColorPrimariesKey, nil) as? String
        #expect(primaries == kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
    }

    @Test("The standby card draws into a frame")
    func standbyCard() throws {
        let image = Artwork.standbyCard(width: 1920, height: 1080, title: "Kelvin Camera", message: "Open Kelvin")
        #expect(image.width == 1920)
        // Background is the brand graphite.
        let corner = pixel(image, at: CGPoint(x: 0.02, y: 0.02))
        #expect(abs(corner.0 - 30) <= 2 && abs(corner.2 - 34) <= 2)
    }
}
