import AVFoundation
import KelvinCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel
    var windows: WindowManager?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 0) {
            stage
            Sidebar(model: model)
                .frame(width: 320)
                .background(Brand.graphite)
        }
        .frame(minWidth: 980, minHeight: 640)
        .background(WindowAccessor { windows?.adopt($0) })
        .onAppear {
            windows?.reopen = { openWindow(id: "main") }
            if windows != nil { NSApp.setActivationPolicy(.regular) }
        }
        // With the window closed Kelvin lives in the menu bar, still feeding Kelvin Camera.
        .onDisappear { if windows != nil { NSApp.setActivationPolicy(.accessory) } }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }

    // MARK: Stage

    @ViewBuilder
    private var stage: some View {
        ZStack {
            Color.black
            if let message = stageMessage {
                message
            } else if let demo = model.demoImage {
                Image(decorative: demo, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                PreviewSurface(model: model)
                if model.framesPerSecond == 0 {
                    ProgressView().controlSize(.small).tint(Brand.ash)
                }
            }
        }
        .overlay(alignment: .topLeading) { statusChip.padding(16).padding(.top, 18) }
        .overlay(alignment: .bottom) { hud.padding(16) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stageMessage: AnyView? {
        if model.cameras.isEmpty {
            return AnyView(Placard(
                symbol: "web.camera", title: "No camera found",
                message: "Connect a USB webcam, or use your Mac's built-in camera or an iPhone with Continuity Camera.",
                action: ("Look again", model.rescan)))
        }
        if !model.isEnabled {
            return AnyView(Placard(
                symbol: "video.slash", title: "Kelvin is off",
                message: "Kelvin isn't using your camera, and its light is off. Apps showing Kelvin Camera see a standby card until you turn Kelvin back on.",
                action: ("Turn Kelvin On", { model.isEnabled = true })))
        }
        if model.cameraAccess == .denied || model.cameraAccess == .restricted {
            return AnyView(Placard(
                symbol: "lock", title: "Kelvin can't see the camera",
                message: "Allow Kelvin under System Settings › Privacy & Security › Camera, then reopen it.",
                action: ("Open Privacy Settings", model.openCameraPrivacySettings)))
        }
        return nil
    }

    @ViewBuilder
    private var statusChip: some View {
        if model.virtualCamera.connected {
            Chip(dot: Brand.live, text: "\(VirtualCamera.name) ready")
        }
    }

    @ViewBuilder
    private var hud: some View {
        if stageMessage == nil {
            HStack(spacing: 10) {
                Text("Drag to reframe  ·  Scroll or pinch to zoom  ·  Double-click to reset")
                    .foregroundStyle(Brand.ash)
                Spacer()
                Text(String(format: "%.2f×", model.look.framing.zoom))
                    .foregroundStyle(Brand.bone)
                if model.framesPerSecond > 0 {
                    Text("\(Int(model.framesPerSecond.rounded())) fps").foregroundStyle(Brand.ash)
                }
            }
            .font(Brand.value)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(.black.opacity(0.55)))
        }
    }
}

private struct Chip: View {
    let dot: Color
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(text)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Brand.bone)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.55)))
    }
}

/// A centred explanation with one way forward.
struct Placard: View {
    let symbol: String
    let title: String
    let message: String
    let action: (String, () -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Brand.ash)
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Brand.bone)
                .padding(.top, 18)
            Text(message)
                .font(Brand.label)
                .foregroundStyle(Brand.ash)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
                .padding(.top, 6)
            if let action {
                PillButton(title: action.0, action: action.1).padding(.top, 20)
            }
        }
    }
}

struct PillButton: View {
    let title: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(prominent ? Brand.graphite : Brand.bone)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(prominent ? Brand.bone : Brand.slate))
            .contentShape(Capsule())
    }
}
