import CUVC
import Foundation

/// One control from the USB Video Class spec, and where it lives on the device.
public struct ControlSpec: Sendable {
    public enum Unit: Sendable { case processing, camera }

    public enum Group: String, Sendable {
        case exposure = "Exposure"
        case picture = "Picture"
        case whiteBalance = "White balance"
        /// Hardware zoom/pan/tilt. Kelvin pins these and frames in software instead.
        case framing = "Framing"
    }

    public let id: String
    public let title: String
    public let group: Group
    public let unit: Unit
    public let selector: UInt8
    public let size: Int
    public let signed: Bool
    /// Some controls (pan/tilt) share one payload; `offset` locates this value inside it.
    public var payloadSize: Int?
    public var offset = 0
    /// Selector of the matching "auto" switch, if the control has one.
    public var autoSelector: UInt8?
    /// What to write to switch auto on, in order of preference, and off. Exposure's auto
    /// switch is a mode bitmap rather than a boolean.
    public var autoOnValues: [UInt8] = [1]
    public var autoOffValue: UInt8 = 0
    /// For a control with a few named settings and no reported range.
    public var options: [(value: Int, label: String)]?

    public static let all: [ControlSpec] = [
        .init(id: "exposureTime", title: "Shutter", group: .exposure, unit: .camera, selector: 0x04, size: 4, signed: false,
              autoSelector: 0x02, autoOnValues: [8, 2], autoOffValue: 1),
        .init(id: "gain", title: "Gain", group: .exposure, unit: .processing, selector: 0x04, size: 2, signed: false),
        .init(id: "backlight", title: "Backlight compensation", group: .exposure, unit: .processing, selector: 0x01, size: 2, signed: false),
        .init(id: "powerLine", title: "Anti-flicker", group: .exposure, unit: .processing, selector: 0x05, size: 1, signed: false,
              options: [(0, "Off"), (1, "50 Hz"), (2, "60 Hz")]),
        .init(id: "brightness", title: "Brightness", group: .picture, unit: .processing, selector: 0x02, size: 2, signed: true),
        .init(id: "contrast", title: "Contrast", group: .picture, unit: .processing, selector: 0x03, size: 2, signed: false),
        .init(id: "saturation", title: "Saturation", group: .picture, unit: .processing, selector: 0x07, size: 2, signed: false),
        .init(id: "sharpness", title: "Sharpness", group: .picture, unit: .processing, selector: 0x08, size: 2, signed: false),
        .init(id: "warmth", title: "Temperature", group: .whiteBalance, unit: .processing, selector: 0x0A, size: 2, signed: false,
              autoSelector: 0x0B),
        .init(id: "zoom", title: "Zoom", group: .framing, unit: .camera, selector: 0x0B, size: 2, signed: false),
        .init(id: "pan", title: "Pan", group: .framing, unit: .camera, selector: 0x0D, size: 4, signed: true, payloadSize: 8, offset: 0),
        .init(id: "tilt", title: "Tilt", group: .framing, unit: .camera, selector: 0x0D, size: 4, signed: true, payloadSize: 8, offset: 4),
    ]
}

/// A connected UVC camera, addressed directly with USB control requests.
public final class UVCCamera {
    private let device: UnsafeMutablePointer<UVCDevice>

    public var vid: UInt16 { device.pointee.vid }
    public var pid: UInt16 { device.pointee.pid }
    public var location: UInt32 { device.pointee.location }
    public var name: String { String(cString: uvc_name(device)) }
    /// Ranges and quirks belong to a camera model, so hardware settings are keyed by model.
    public var modelKey: String { String(format: "%04x:%04x", vid, pid) }

    private init(device: UnsafeMutablePointer<UVCDevice>) {
        self.device = device
    }

    deinit {
        uvc_close(device)
    }

    public static func connected() -> [UVCCamera] {
        var slots = [UnsafeMutablePointer<UVCDevice>?](repeating: nil, count: 16)
        let count = Int(uvc_open_all(&slots, Int32(slots.count)))
        return slots.prefix(count).compactMap { $0.map(UVCCamera.init) }
    }

    /// The UVC camera behind an AVFoundation device. A USB camera's unique ID is its location
    /// followed by its vendor and product ID in hex, e.g. "0x14100000046d0821".
    public static func matching(captureDeviceID uniqueID: String, in cameras: [UVCCamera]) -> UVCCamera? {
        let id = uniqueID.lowercased()
        let exact = cameras.first { id == String(format: "0x%x%04x%04x", $0.location, $0.vid, $0.pid) }
        return exact ?? cameras.first { id.hasSuffix(String(format: "%04x%04x", $0.vid, $0.pid)) }
    }

    public func read(_ spec: ControlSpec, request: Int32 = UVC_GET_CUR) -> Int? {
        guard let payload = get(spec, selector: spec.selector, size: spec.payloadSize ?? spec.size, request: request) else {
            return nil
        }
        var raw: UInt64 = 0
        for i in 0..<spec.size {
            raw |= UInt64(payload[spec.offset + i]) << (8 * UInt64(i))
        }
        guard spec.signed else { return Int(raw) }
        let shift = UInt64(64 - 8 * spec.size)
        return Int(Int64(bitPattern: raw << shift) >> Int64(shift))
    }

    @discardableResult
    public func write(_ spec: ControlSpec, value: Int) -> Bool {
        var payload = [UInt8](repeating: 0, count: spec.size)
        if let payloadSize = spec.payloadSize {
            // Keep the sibling values that live in the same payload.
            guard let current = get(spec, selector: spec.selector, size: payloadSize, request: UVC_GET_CUR) else {
                return false
            }
            payload = current
        }
        for i in 0..<spec.size {
            payload[spec.offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i))
        }
        return uvc_set(device, unitID(spec), spec.selector, payload, UInt16(payload.count)) == 0
    }

    public func readAuto(_ spec: ControlSpec, request: Int32 = UVC_GET_CUR) -> Bool? {
        guard let selector = spec.autoSelector else { return nil }
        return get(spec, selector: selector, size: 1, request: request).map { $0[0] != spec.autoOffValue && $0[0] != 0 }
    }

    @discardableResult
    public func writeAuto(_ spec: ControlSpec, on: Bool) -> Bool {
        guard let selector = spec.autoSelector else { return false }
        for value in on ? spec.autoOnValues : [spec.autoOffValue] {
            if uvc_set(device, unitID(spec), selector, [value], 1) == 0 { return true }
        }
        return false
    }

    private func unitID(_ spec: ControlSpec) -> UInt8 {
        spec.unit == .processing ? device.pointee.processingUnit : device.pointee.cameraTerminal
    }

    private func get(_ spec: ControlSpec, selector: UInt8, size: Int, request: Int32) -> [UInt8]? {
        let unit = unitID(spec)
        guard unit != 0 else { return nil }
        var payload = [UInt8](repeating: 0, count: size)
        guard uvc_get(device, unit, selector, UInt8(request), &payload, UInt16(size)) == 0 else { return nil }
        return payload
    }
}
