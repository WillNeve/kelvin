import CoreGraphics
import Foundation

/// The sizes a framing is resolved against: the camera's picture and the picture Kelvin sends out.
public struct FrameGeometry: Equatable, Sendable {
    public var source: CGSize
    public var output: CGSize

    public init(source: CGSize, output: CGSize) {
        self.source = source
        self.output = output
    }

    var sourceAspect: Double { Double(source.width / max(source.height, 1)) }
    var outputAspect: Double { Double(output.width / max(output.height, 1)) }
}

/// Which part of the camera's picture becomes the output, as plain numbers.
///
/// This is what makes zoom predictable. Hardware zoom on most webcams is a vendor-defined crop
/// whose effect changes with the resolution an app happens to ask for. Here, zoom `z` always
/// means the output shows exactly `1/z` of the width and height of the widest output-shaped
/// region of the sensor, on every camera, at every resolution.
public struct Framing: Equatable, Sendable {
    public static let zoomRange: ClosedRange<Double> = 1...4
    public static let zoomPresets: [Double] = [1, 1.5, 2, 3, 4]

    public var zoom: Double
    /// Centre of the output within the source, normalised to 0...1 with the origin top-left.
    public var center: CGPoint
    /// Flip the output left to right.
    public var mirrored: Bool

    public init(zoom: Double = 1, center: CGPoint = CGPoint(x: 0.5, y: 0.5), mirrored: Bool = false) {
        self.zoom = zoom
        self.center = center
        self.mirrored = mirrored
    }

    public static let standard = Framing()

    /// The crop's size as a fraction of the source's width and height.
    public func cropSize(in geometry: FrameGeometry) -> CGSize {
        let source = geometry.sourceAspect, output = geometry.outputAspect
        // At 1x the crop is the largest output-shaped rectangle the source can hold.
        let base = source >= output
            ? CGSize(width: output / source, height: 1)
            : CGSize(width: 1, height: source / output)
        let z = zoom.clamped(to: Self.zoomRange)
        return CGSize(width: base.width / z, height: base.height / z)
    }

    /// The same framing with zoom in range and the crop kept inside the source.
    public func clamped(in geometry: FrameGeometry) -> Framing {
        var result = self
        result.zoom = zoom.clamped(to: Self.zoomRange)
        let size = result.cropSize(in: geometry)
        func clamp(_ value: Double, _ extent: Double) -> Double {
            extent >= 1 - 1e-9 ? 0.5 : value.clamped(to: (extent / 2)...(1 - extent / 2))
        }
        result.center = CGPoint(x: clamp(center.x, size.width), y: clamp(center.y, size.height))
        return result
    }

    /// The crop in normalised source coordinates, origin top-left.
    public func cropRect(in geometry: FrameGeometry) -> CGRect {
        let framing = clamped(in: geometry)
        let size = framing.cropSize(in: geometry)
        return CGRect(x: framing.center.x - size.width / 2, y: framing.center.y - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// The crop in source pixels, origin top-left.
    public func pixelCropRect(in geometry: FrameGeometry) -> CGRect {
        let rect = cropRect(in: geometry)
        return CGRect(x: rect.minX * geometry.source.width, y: rect.minY * geometry.source.height,
                      width: rect.width * geometry.source.width, height: rect.height * geometry.source.height)
    }

    /// Output pixels per source pixel. Above 1 the picture is being enlarged, so detail is invented.
    public func upscale(in geometry: FrameGeometry) -> Double {
        Double(geometry.output.width / max(pixelCropRect(in: geometry).width, 1))
    }

    /// Zooms while keeping the point under `anchor` still, the way a map zooms under the cursor.
    /// `anchor` is a position in the output picture as displayed (mirrored or not), 0...1 top-left.
    public func zoomed(to newZoom: Double, anchor: CGPoint = CGPoint(x: 0.5, y: 0.5), in geometry: FrameGeometry) -> Framing {
        let before = cropRect(in: geometry)
        let a = CGPoint(x: mirrored ? 1 - anchor.x : anchor.x, y: anchor.y)
        let pinned = CGPoint(x: before.minX + a.x * before.width, y: before.minY + a.y * before.height)
        var result = self
        result.zoom = newZoom.clamped(to: Self.zoomRange)
        let size = result.cropSize(in: geometry)
        result.center = CGPoint(x: pinned.x - a.x * size.width + size.width / 2,
                                y: pinned.y - a.y * size.height + size.height / 2)
        return result.clamped(in: geometry)
    }

    /// Moves the picture by `translation`, a fraction of the output as displayed, so the content
    /// follows a drag: dragging right by half the preview's width moves the scene right by half a frame.
    public func panned(by translation: CGVector, in geometry: FrameGeometry) -> Framing {
        let size = cropSize(in: geometry)
        let dx = mirrored ? -translation.dx : translation.dx
        var result = self
        result.center = CGPoint(x: center.x - dx * size.width, y: center.y - translation.dy * size.height)
        return result.clamped(in: geometry)
    }

    /// A step from here toward `target`. Zoom moves in log space so every doubling takes the same time.
    public func interpolated(toward target: Framing, by t: Double) -> Framing {
        let t = t.clamped(to: 0...1)
        let zoom = exp(log(self.zoom) + (log(target.zoom) - log(self.zoom)) * t)
        let center = CGPoint(x: self.center.x + (target.center.x - self.center.x) * t,
                             y: self.center.y + (target.center.y - self.center.y) * t)
        return Framing(zoom: zoom, center: center, mirrored: target.mirrored)
    }

    public func isClose(to other: Framing) -> Bool {
        abs(log(zoom) - log(other.zoom)) < 0.001
            && abs(center.x - other.center.x) < 0.0005 && abs(center.y - other.center.y) < 0.0005
            && mirrored == other.mirrored
    }
}

extension Framing: Codable {
    private enum CodingKeys: String, CodingKey { case zoom, centerX, centerY, mirrored }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            zoom: try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1,
            center: CGPoint(x: try c.decodeIfPresent(Double.self, forKey: .centerX) ?? 0.5,
                            y: try c.decodeIfPresent(Double.self, forKey: .centerY) ?? 0.5),
            mirrored: try c.decodeIfPresent(Bool.self, forKey: .mirrored) ?? false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(zoom, forKey: .zoom)
        try c.encode(Double(center.x), forKey: .centerX)
        try c.encode(Double(center.y), forKey: .centerY)
        try c.encode(mirrored, forKey: .mirrored)
    }
}

extension Comparable {
    public func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

extension CGFloat {
    public func clamped(to range: ClosedRange<Double>) -> Double { Double(self).clamped(to: range) }
}
