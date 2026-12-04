import CoreGraphics
import Foundation
import Testing
@testable import KelvinCore

private let output = CGSize(width: 1920, height: 1080)
private let fourByThree = FrameGeometry(source: CGSize(width: 1440, height: 1080), output: output)
private let sixteenByNine = FrameGeometry(source: CGSize(width: 1920, height: 1080), output: output)
private let ultrawide = FrameGeometry(source: CGSize(width: 2560, height: 1080), output: output)

private func close(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }
private func close(_ a: CGRect, _ b: CGRect, _ tolerance: Double = 1e-6) -> Bool {
    close(a.minX, b.minX, tolerance) && close(a.minY, b.minY, tolerance)
        && close(a.width, b.width, tolerance) && close(a.height, b.height, tolerance)
}

@Suite("Framing")
struct FramingTests {
    @Test("1x is the widest output-shaped crop of the source")
    func baseCrop() {
        #expect(close(Framing().pixelCropRect(in: fourByThree), CGRect(x: 0, y: 135, width: 1440, height: 810)))
        #expect(close(Framing().pixelCropRect(in: sixteenByNine), CGRect(x: 0, y: 0, width: 1920, height: 1080)))
        // A source wider than the output loses its sides, not its top and bottom.
        #expect(close(Framing().pixelCropRect(in: ultrawide), CGRect(x: 320, y: 0, width: 1920, height: 1080)))
    }

    @Test("Zoom z shows exactly 1/z of the 1x field of view, whatever the camera",
          arguments: [1.0, 1.25, 1.5, 2, 2.5, 3, 4])
    func zoomIsExact(zoom: Double) {
        for geometry in [fourByThree, sixteenByNine, ultrawide] {
            let base = Framing().cropSize(in: geometry)
            let zoomed = Framing(zoom: zoom).cropSize(in: geometry)
            #expect(close(zoomed.width * zoom, base.width))
            #expect(close(zoomed.height * zoom, base.height))
            // And the crop always has the output's shape, so nothing is ever stretched.
            let pixels = Framing(zoom: zoom).pixelCropRect(in: geometry)
            #expect(close(pixels.width / pixels.height, 16.0 / 9.0, 1e-9))
        }
    }

    @Test("2x crops the centre quarter")
    func twoTimes() {
        #expect(close(Framing(zoom: 2).pixelCropRect(in: sixteenByNine), CGRect(x: 480, y: 270, width: 960, height: 540)))
        #expect(close(Framing(zoom: 2).upscale(in: sixteenByNine), 2))
    }

    @Test("Zoom is held to its range")
    func zoomRange() {
        #expect(Framing(zoom: 0.2).clamped(in: sixteenByNine).zoom == 1)
        #expect(Framing(zoom: 12).clamped(in: sixteenByNine).zoom == 4)
        #expect(close(Framing(zoom: 12).cropSize(in: sixteenByNine).width, 0.25))
    }

    @Test("The crop never leaves the source")
    func clamping() {
        let corner = Framing(zoom: 2, center: CGPoint(x: 0, y: 0)).clamped(in: fourByThree)
        #expect(close(corner.center.x, 0.25))
        #expect(close(corner.center.y, 0.1875))
        let rect = Framing(zoom: 2, center: CGPoint(x: 5, y: -5)).cropRect(in: fourByThree)
        #expect(rect.minX >= 0 && rect.maxX <= 1 && rect.minY >= 0 && rect.maxY <= 1)
        // At 1x a 16:9 source has no room to move at all.
        #expect(Framing(center: CGPoint(x: 0.9, y: 0.1)).clamped(in: sixteenByNine).center == CGPoint(x: 0.5, y: 0.5))
        // A 4:3 source has room vertically even at 1x.
        #expect(close(Framing(center: CGPoint(x: 0.5, y: 0)).clamped(in: fourByThree).center.y, 0.375))
    }

    @Test("Zooming keeps the point under the cursor still")
    func anchoredZoom() {
        let before = Framing().cropRect(in: fourByThree)
        let anchor = CGPoint(x: 0, y: 0)
        let after = Framing().zoomed(to: 2, anchor: anchor, in: fourByThree).cropRect(in: fourByThree)
        #expect(close(after.minX, before.minX))
        #expect(close(after.minY, before.minY))
        #expect(close(after.width, before.width / 2))

        // Anchored anywhere, the source point under the anchor is the same before and after.
        let start = Framing(zoom: 1.5, center: CGPoint(x: 0.45, y: 0.55))
        let a = CGPoint(x: 0.7, y: 0.3)
        let r0 = start.cropRect(in: fourByThree)
        let r1 = start.zoomed(to: 2.2, anchor: a, in: fourByThree).cropRect(in: fourByThree)
        #expect(close(r0.minX + a.x * r0.width, r1.minX + a.x * r1.width, 1e-9))
        #expect(close(r0.minY + a.y * r0.height, r1.minY + a.y * r1.height, 1e-9))
    }

    @Test("Zooming about the centre keeps the centre")
    func centredZoom() {
        let start = Framing(zoom: 2, center: CGPoint(x: 0.4, y: 0.45))
        let zoomed = start.zoomed(to: 3, in: fourByThree)
        #expect(close(zoomed.center.x, 0.4))
        #expect(close(zoomed.center.y, 0.45))
    }

    @Test("Dragging moves the picture with the pointer, mirrored or not")
    func panning() {
        let start = Framing(zoom: 2)
        // Dragging right by half the frame reveals what was to the left.
        #expect(close(start.panned(by: CGVector(dx: 0.5, dy: 0), in: sixteenByNine).center.x, 0.25))
        #expect(close(start.panned(by: CGVector(dx: 0, dy: 0.5), in: sixteenByNine).center.y, 0.25))
        var mirrored = start
        mirrored.mirrored = true
        #expect(close(mirrored.panned(by: CGVector(dx: 0.5, dy: 0), in: sixteenByNine).center.x, 0.75))
    }

    @Test("Mirroring flips the zoom anchor too")
    func mirroredAnchor() {
        let plain = Framing().zoomed(to: 2, anchor: CGPoint(x: 1, y: 0.5), in: sixteenByNine)
        let flipped = Framing(mirrored: true).zoomed(to: 2, anchor: CGPoint(x: 0, y: 0.5), in: sixteenByNine)
        #expect(close(plain.center.x, flipped.center.x))
    }

    @Test("Smoothing moves zoom evenly in log space and lands on the target")
    func interpolation() {
        let a = Framing(zoom: 1), b = Framing(zoom: 4, center: CGPoint(x: 0.3, y: 0.7))
        let half = a.interpolated(toward: b, by: 0.5)
        #expect(close(half.zoom, 2))
        #expect(close(half.center.x, 0.4))
        #expect(a.interpolated(toward: b, by: 1).isClose(to: b))
        #expect(a.interpolated(toward: b, by: 0) .isClose(to: a))
    }

    @Test("Framing survives a round trip and tolerates missing fields")
    func coding() throws {
        let framing = Framing(zoom: 2.5, center: CGPoint(x: 0.2, y: 0.8), mirrored: true)
        let data = try JSONEncoder().encode(framing)
        #expect(try JSONDecoder().decode(Framing.self, from: data) == framing)
        let partial = try JSONDecoder().decode(Framing.self, from: Data(#"{"zoom": 3}"#.utf8))
        #expect(partial == Framing(zoom: 3))
    }
}
