import CUVC
import Foundation
import KelvinCore

/// A UVC control as the camera reports it, plus the value Kelvin last set.
struct HardwareControl: Identifiable, Equatable {
    let spec: ControlSpec
    let min: Int
    let max: Int
    let step: Int
    let defaultValue: Int
    let defaultAuto: Bool?
    var value: Int
    var auto: Bool?

    var id: String { spec.id }

    static func == (a: HardwareControl, b: HardwareControl) -> Bool {
        a.id == b.id && a.min == b.min && a.max == b.max && a.value == b.value && a.auto == b.auto
    }

    func formatted(_ v: Int) -> String {
        if let options = spec.options { return options.first { $0.value == v }?.label ?? "\(v)" }
        if spec.id == "exposureTime" {
            // UVC counts exposure in units of 100 µs.
            let seconds = Double(v) / 10_000
            return seconds >= 0.5 ? String(format: "%.1f s", seconds) : "1/\(Int((1 / Swift.max(seconds, 0.0001)).rounded())) s"
        }
        if spec.id == "warmth" { return "\(v) K" }
        return "\(v)"
    }
}

/// The physical camera's own settings, for cameras that expose them over USB. Applied in the
/// camera before Kelvin sees the picture, which is where exposure and white balance belong.
final class HardwareControls: ObservableObject {
    @Published private(set) var cameraName: String?
    @Published private(set) var controls: [HardwareControl] = []

    private var camera: UVCCamera?
    private let store: SettingsStore
    private var autoTimer: Timer?

    init(store: SettingsStore) {
        self.store = store
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.readAutoValues() }
        RunLoop.main.add(timer, forMode: .common)
        autoTimer = timer
    }

    func group(_ group: ControlSpec.Group) -> [HardwareControl] { controls.filter { $0.spec.group == group } }

    /// Finds the UVC camera behind `captureDeviceID` (none for built-in and Continuity cameras).
    func attach(captureDeviceID: String?) {
        camera = captureDeviceID.flatMap { UVCCamera.matching(captureDeviceID: $0, in: UVCCamera.connected()) }
        cameraName = camera?.name
        load()
    }

    private func load() {
        controls = []
        guard let camera else { return }
        let saved = store.hardwareValues(for: camera.modelKey)
        for spec in ControlSpec.all {
            if spec.group == .framing {
                pinFraming(spec, on: camera)
                continue
            }
            let auto = camera.readAuto(spec)
            var control: HardwareControl
            if let options = spec.options {
                guard let current = camera.read(spec), let first = options.first, let last = options.last else { continue }
                control = HardwareControl(spec: spec, min: first.value, max: last.value, step: 1,
                                          defaultValue: camera.read(spec, request: UVC_GET_DEF) ?? current,
                                          defaultAuto: nil, value: current, auto: nil)
            } else {
                guard let min = camera.read(spec, request: UVC_GET_MIN), let max = camera.read(spec, request: UVC_GET_MAX),
                      min < max, let current = camera.read(spec) else { continue }
                control = HardwareControl(spec: spec, min: min, max: max,
                                          step: Swift.max(1, camera.read(spec, request: UVC_GET_RES) ?? 1),
                                          defaultValue: camera.read(spec, request: UVC_GET_DEF) ?? current,
                                          defaultAuto: camera.readAuto(spec, request: UVC_GET_DEF) ?? auto,
                                          value: current, auto: auto)
            }
            if let value = saved[spec.id] { control.value = Swift.min(Swift.max(value, control.min), control.max) }
            if control.auto != nil, let value = saved[spec.id + ".auto"] { control.auto = value != 0 }
            controls.append(control)
        }
        // A camera forgets everything when it's unplugged, so put the saved settings back.
        if !saved.isEmpty { apply() }
    }

    /// Hardware zoom on webcams is a vendor-specific crop whose effect depends on the resolution
    /// requested. Holding it at its widest gives the software framing the whole sensor to work with.
    private func pinFraming(_ spec: ControlSpec, on camera: UVCCamera) {
        let target = spec.id == "zoom" ? camera.read(spec, request: UVC_GET_MIN) : camera.read(spec, request: UVC_GET_DEF)
        if let target, camera.read(spec) != target { camera.write(spec, value: target) }
    }

    private func apply() {
        guard let camera else { return }
        for control in controls {
            if let auto = control.auto { camera.writeAuto(control.spec, on: auto) }
            if control.auto != true { camera.write(control.spec, value: control.value) }
        }
    }

    func set(_ id: String, to value: Int) {
        guard let camera, let i = controls.firstIndex(where: { $0.id == id }), controls[i].value != value else { return }
        controls[i].value = value
        camera.write(controls[i].spec, value: value)
        save()
    }

    func setAuto(_ id: String, on: Bool) {
        guard let camera, let i = controls.firstIndex(where: { $0.id == id }) else { return }
        controls[i].auto = on
        camera.writeAuto(controls[i].spec, on: on)
        // Leaving auto pins the camera to the value the slider shows.
        if !on { camera.write(controls[i].spec, value: controls[i].value) }
        save()
    }

    func resetToDefaults() {
        for i in controls.indices {
            controls[i].value = controls[i].defaultValue
            controls[i].auto = controls[i].defaultAuto
        }
        apply()
        save()
    }

    /// While a control is on auto the camera keeps choosing its value; show what it chose.
    private func readAutoValues() {
        guard let camera else { return }
        for i in controls.indices where controls[i].auto == true {
            if let value = camera.read(controls[i].spec), value != controls[i].value {
                controls[i].value = Swift.min(Swift.max(value, controls[i].min), controls[i].max)
            }
        }
    }

    private func save() {
        guard let camera else { return }
        var values: [String: Int] = [:]
        for control in controls {
            values[control.id] = control.value
            if let auto = control.auto { values[control.id + ".auto"] = auto ? 1 : 0 }
        }
        store.setHardwareValues(values, for: camera.modelKey)
    }

    /// For screenshots: controls as a typical USB webcam reports them.
    func loadDemo() {
        cameraName = "HD Pro Webcam C920"
        func spec(_ id: String) -> ControlSpec { ControlSpec.all.first { $0.id == id }! }
        controls = [
            HardwareControl(spec: spec("exposureTime"), min: 3, max: 2047, step: 1, defaultValue: 250, defaultAuto: true, value: 333, auto: true),
            HardwareControl(spec: spec("gain"), min: 0, max: 255, step: 1, defaultValue: 0, defaultAuto: nil, value: 64, auto: nil),
            HardwareControl(spec: spec("powerLine"), min: 0, max: 2, step: 1, defaultValue: 2, defaultAuto: nil, value: 1, auto: nil),
            HardwareControl(spec: spec("warmth"), min: 2000, max: 6500, step: 1, defaultValue: 4000, defaultAuto: true, value: 4650, auto: false),
        ]
    }
}
