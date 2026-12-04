import KelvinCore
import SwiftUI

struct Sidebar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Kelvin")
                        .font(Brand.wordmark)
                        .foregroundStyle(Brand.bone)
                    Spacer()
                    Toggle("On", isOn: $model.isEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(Brand.live)
                        .help(model.isEnabled ? "Turn Kelvin off (⇧⌘K)" : "Turn Kelvin on (⇧⌘K)")
                }
                cameraPicker
                VirtualCameraCard(model: model, manager: model.extensionManager)
                ProfileBar(model: model)
            }
            .padding(.horizontal, 20)
            .padding(.top, 34)
            .padding(.bottom, 14)

            Rectangle().fill(Brand.slate).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    section("Framing") { FramingControls(model: model) }
                    ForEach(Adjustments.Group.allCases, id: \.self) { group in
                        section(group.rawValue) {
                            ForEach(group.parameters, id: \.self) { parameter in
                                AdjustmentRow(parameter: parameter, value: model.look.adjustments[parameter]) {
                                    model.setAdjustment(parameter, $0)
                                }
                            }
                        }
                    }
                    if !model.hardware.controls.isEmpty {
                        section("Camera hardware") { HardwareSection(hardware: model.hardware) }
                    }
                    section("Input") { inputSection }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }

            Rectangle().fill(Brand.slate).frame(height: 1)
            footer
        }
    }

    // MARK: Header

    @ViewBuilder
    private var cameraPicker: some View {
        if model.cameras.isEmpty {
            Text("No camera").font(Brand.value).foregroundStyle(Brand.ash)
        } else {
            Menu {
                ForEach(model.cameras) { camera in
                    Toggle(isOn: Binding(get: { camera.id == model.selectedCameraID }, set: { _ in model.selectCamera(camera.id) })) {
                        Label(camera.name, systemImage: camera.symbol)
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: model.selectedCamera?.symbol ?? "web.camera")
                        .foregroundStyle(Brand.ash)
                    Text(model.selectedCamera?.name ?? "Choose a camera")
                        .foregroundStyle(Brand.bone)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Brand.ash)
                }
                .font(Brand.value)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Brand.slate))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        }
    }

    // MARK: Sections

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let expanded = model.expandedSections.contains(title)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    if expanded { model.expandedSections.remove(title) } else { model.expandedSections.insert(title) }
                }
            } label: {
                HStack {
                    Text(title.uppercased())
                        .font(Brand.heading)
                        .kerning(0.6)
                        .foregroundStyle(Brand.ash)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Brand.ash)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                content().padding(.bottom, 10)
            }
        }
    }

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Resolution").font(Brand.label).foregroundStyle(Brand.bone)
                Spacer()
                Picker("Resolution", selection: Binding(get: { model.captureFormatID }, set: { model.setCaptureFormat($0) })) {
                    Text("Automatic").tag(String?.none)
                    Divider()
                    ForEach(model.formatOptions) { option in
                        Text(option.label).tag(Optional(option.id))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            Caption(text: inputDescription)
        }
    }

    private var inputDescription: String {
        let output = "Kelvin Camera sends \(VirtualCamera.width) × \(VirtualCamera.height) at \(VirtualCamera.frameRate) fps."
        guard let size = model.sourceSize else { return output }
        let source = "The camera is sending \(Int(size.width)) × \(Int(size.height))."
        let auto = model.captureFormatID == nil ? " Automatic picks the most detail available at a smooth frame rate, so zooming stays sharp." : ""
        return "\(source) \(output)\(auto)"
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Text(model.isCapturing ? "Using \(model.selectedCamera?.name ?? "camera")" : "Not using your camera")
                .font(Brand.value)
                .foregroundStyle(Brand.ash)
                .lineLimit(1)
                .help("Kelvin uses the camera only while it's on. Turn it off with the switch above, the menu bar icon or ⇧⌘K.")
            Spacer()
            Menu("Reset") {
                Button("Reset Framing", action: model.resetFraming)
                Button("Reset Adjustments", action: model.resetAdjustments)
                Divider()
                Button("Reset Everything…") { model.confirmingReset = true }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .font(Brand.value)
            .foregroundStyle(Brand.bone)
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .confirmationDialog("Reset framing, adjustments and camera hardware settings?", isPresented: $model.confirmingReset) {
            Button("Reset Everything", role: .destructive, action: model.resetEverything)
        } message: {
            Text("Saved profiles are kept.")
        }
    }
}

struct Caption: View {
    let text: String
    var color: Color = Brand.ash

    var body: some View {
        Text(text)
            .font(Brand.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Framing

struct FramingControls: View {
    @ObservedObject var model: AppModel

    private static let logMax = log(Framing.zoomRange.upperBound)

    var body: some View {
        let framing = model.look.framing
        let presets = Framing.zoomPresets
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 3) {
                RowHeader(title: "Zoom", value: String(format: "%.2f×", framing.zoom))
                // Logarithmic, so 1× to 2× is as far as 2× to 4×.
                TrackSlider(value: log(framing.zoom) / Self.logMax, range: 0...1) { model.setZoom(exp($0 * Self.logMax)) }
            }
            StepPicker(
                labels: presets.map { $0 == $0.rounded() ? "\(Int($0))×" : "\($0)×" },
                selected: presets.firstIndex { abs($0 - framing.zoom) < 0.01 },
                onSelect: { model.setZoom(presets[$0]) }
            )
            if let geometry = model.geometry {
                CropMap(crop: framing.cropRect(in: geometry), sourceAspect: Double(geometry.source.width / geometry.source.height),
                        onMove: model.setCenter)
                    .frame(maxWidth: 200)
                    .frame(maxWidth: .infinity)
                Caption(text: detail(framing, geometry), color: framing.upscale(in: geometry) > 2 ? Brand.amber : Brand.ash)
            }
            HStack(spacing: 8) {
                PillButton(title: "Centre") { model.setCenter(CGPoint(x: 0.5, y: 0.5)) }
                Spacer()
                Toggle("Mirror", isOn: Binding(get: { framing.mirrored }, set: { _ in model.toggleMirror() }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(Brand.value)
                    .foregroundStyle(Brand.ash)
                    .help("Flips what other apps receive. Most video apps already mirror your self-view, so leave this off unless text looks backwards to others.")
            }
        }
    }

    private func detail(_ framing: Framing, _ geometry: FrameGeometry) -> String {
        let crop = framing.pixelCropRect(in: geometry)
        var text = "Showing \(Int(crop.width.rounded())) × \(Int(crop.height.rounded())) of the camera's \(Int(geometry.source.width)) × \(Int(geometry.source.height))."
        let upscale = framing.upscale(in: geometry)
        if upscale > 1.05 {
            text += String(format: " Enlarged %.1f× to fill 1080p", upscale)
            text += upscale > 2 ? ", so expect softness." : "."
        }
        return text
    }
}

// MARK: Rows

struct RowHeader: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(Brand.label).foregroundStyle(Brand.bone)
            Spacer()
            Text(value).font(Brand.value).foregroundStyle(Brand.ash)
        }
    }
}

struct AdjustmentRow: View {
    let parameter: Adjustments.Parameter
    let value: Double
    let onChange: (Double) -> Void

    var body: some View {
        VStack(spacing: 3) {
            RowHeader(title: parameter.title, value: parameter.format(value))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onChange(parameter.defaultValue) }
                .help("Double-click to reset")
            TrackSlider(
                value: value, range: parameter.range,
                origin: parameter.isBipolar ? parameter.defaultValue : nil,
                gradient: gradient
            ) { onChange(snap($0)) }
        }
    }

    private var gradient: LinearGradient? {
        switch parameter {
        case .temperature: Brand.ramp
        case .tint: Brand.tintRamp
        default: nil
        }
    }

    /// Sticks to the default near the middle, so "no change" is easy to land on.
    private func snap(_ raw: Double) -> Double {
        let span = parameter.range.upperBound - parameter.range.lowerBound
        if abs(raw - parameter.defaultValue) < span * 0.015 { return parameter.defaultValue }
        return parameter == .temperature ? (raw / 50).rounded() * 50 : raw
    }
}

struct HardwareSection: View {
    @ObservedObject var hardware: HardwareControls

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach([ControlSpec.Group.exposure, .whiteBalance, .picture], id: \.self) { group in
                ForEach(hardware.group(group)) { control in
                    HardwareRow(control: control, hardware: hardware)
                }
            }
            Caption(text: "Set inside \(hardware.cameraName ?? "the camera") before Kelvin sees the picture. Kelvin holds the camera's own zoom at its widest and frames in software, so zoom levels mean the same on every camera.")
        }
    }
}

struct HardwareRow: View {
    let control: HardwareControl
    let hardware: HardwareControls

    var body: some View {
        let auto = control.auto == true
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                Text(control.spec.title).font(Brand.label).foregroundStyle(Brand.bone)
                if control.spec.options == nil {
                    Text(verbatim: control.formatted(control.value)).font(Brand.value).foregroundStyle(Brand.ash)
                }
                Spacer()
                if control.auto != nil {
                    Toggle("Auto", isOn: Binding(get: { auto }, set: { hardware.setAuto(control.id, on: $0) }))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(Brand.value)
                        .foregroundStyle(Brand.ash)
                }
            }
            if let options = control.spec.options {
                StepPicker(labels: options.map(\.label), selected: options.firstIndex { $0.value == control.value }) {
                    hardware.set(control.id, to: options[$0].value)
                }
            } else {
                TrackSlider(
                    value: Double(control.value), range: Double(control.min)...Double(control.max),
                    gradient: control.spec.group == .whiteBalance ? Brand.ramp : nil, enabled: !auto
                ) {
                    let stepped = control.min + Int((($0 - Double(control.min)) / Double(control.step)).rounded()) * control.step
                    hardware.set(control.id, to: stepped)
                }
            }
        }
    }
}
