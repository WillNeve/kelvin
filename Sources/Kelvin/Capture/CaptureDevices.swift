import AVFoundation
import KelvinCore

/// A camera Kelvin can read from.
struct CameraInfo: Identifiable, Hashable {
    enum Kind { case builtIn, external, continuity }

    let id: String
    let name: String
    let kind: Kind

    var symbol: String {
        switch kind {
        case .builtIn: "laptopcomputer"
        case .external: "web.camera"
        case .continuity: "iphone"
        }
    }
}

/// One resolution a camera offers, at the best frame rate it manages there.
struct CaptureFormatOption: Identifiable, Hashable {
    let width: Int32
    let height: Int32
    let maxFrameRate: Double

    var id: String { "\(width)x\(height)" }
    var label: String { "\(width) × \(height)  ·  \(Int(maxFrameRate.rounded())) fps" }
}

enum CaptureDevices {
    static func discover() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
            mediaType: .video, position: .unspecified
        ).devices.filter { !isKelvinCamera($0) }
    }

    /// Kelvin must never read its own output: that would be a feedback loop.
    static func isKelvinCamera(_ device: AVCaptureDevice) -> Bool {
        device.uniqueID.caseInsensitiveCompare(VirtualCamera.deviceID.uuidString) == .orderedSame
            || device.modelID == VirtualCamera.model
            || device.localizedName == VirtualCamera.name
    }

    static func info(for device: AVCaptureDevice) -> CameraInfo {
        let kind: CameraInfo.Kind = switch device.deviceType {
        case .builtInWideAngleCamera: .builtIn
        case .continuityCamera, .deskViewCamera: .continuity
        default: .external
        }
        return CameraInfo(id: device.uniqueID, name: device.localizedName, kind: kind)
    }

    static func formatOptions(for device: AVCaptureDevice) -> [CaptureFormatOption] {
        var best: [String: CaptureFormatOption] = [:]
        for format in device.formats {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let option = CaptureFormatOption(width: size.width, height: size.height, maxFrameRate: maxFrameRate(format))
            if (best[option.id]?.maxFrameRate ?? 0) < option.maxFrameRate { best[option.id] = option }
        }
        return best.values.sorted { ($0.width * $0.height, $0.maxFrameRate) > ($1.width * $1.height, $1.maxFrameRate) }
    }

    /// The format for a chosen option, or Kelvin's own pick: the most detail available for a
    /// 16:9 picture at a smooth frame rate, so zooming in keeps as much real detail as possible.
    static func format(for device: AVCaptureDevice, optionID: String?) -> AVCaptureDevice.Format? {
        /// Width of the widest 16:9 crop the format can supply, then total area (room to pan) as a tie-break.
        func score(_ f: AVCaptureDevice.Format) -> (Double, Int32) {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let aspect = Double(VirtualCamera.width) / Double(VirtualCamera.height)
            return (min(Double(d.width), Double(d.height) * aspect), d.width * d.height)
        }
        func id(_ f: AVCaptureDevice.Format) -> String {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return "\(d.width)x\(d.height)"
        }
        // Among formats of one size, prefer the fastest, then the camera's native 4:2:0 layout.
        func better(_ a: AVCaptureDevice.Format, _ b: AVCaptureDevice.Format) -> Bool {
            let (ra, rb) = (maxFrameRate(a), maxFrameRate(b))
            if ra != rb { return ra < rb }
            return !isBiPlanar(a) && isBiPlanar(b)
        }
        if let optionID, let chosen = device.formats.filter({ id($0) == optionID }).max(by: better) {
            return chosen
        }
        let smooth = device.formats.filter {
            let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return maxFrameRate($0) >= 29 && d.width <= 3840 && d.width >= d.height
        }
        if let pick = smooth.max(by: { score($0) != score($1) ? score($0) < score($1) : better($0, $1) }) {
            return pick
        }
        return device.formats.max { maxFrameRate($0) < maxFrameRate($1) }
    }

    static func maxFrameRate(_ format: AVCaptureDevice.Format) -> Double {
        format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
    }

    private static func isBiPlanar(_ format: AVCaptureDevice.Format) -> Bool {
        let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
        return subtype == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || subtype == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    }
}
