import AppKit
import KelvinCore
import SwiftUI

struct KelvinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Kelvin", id: "main") {
            ContentView(model: delegate.model, windows: delegate.windows)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 760)
        .commands { KelvinCommands(model: delegate.model, windows: delegate.windows) }
    }
}

/// Owns the long-lived pieces, so they outlive the window: Kelvin keeps running in the menu bar.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let windows = WindowManager()
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItemController(model: model, windows: windows)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Clicking the Dock icon (or opening the app again from Finder) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windows.show()
        return false
    }
}

struct KelvinCommands: Commands {
    @ObservedObject var model: AppModel
    let windows: WindowManager

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Uninstall Virtual Camera…") { model.extensionManager.uninstall() }
                .disabled(model.extensionManager.status != .installed && !model.virtualCamera.connected)
        }
        CommandGroup(replacing: .windowSize) {
            Button("Hide to Menu Bar") { windows.hide() }.keyboardShortcut("m", modifiers: .command)
            Button("Zoom Window") { NSApp.keyWindow?.zoom(nil) }
        }
        CommandMenu("Picture") {
            Button(model.isEnabled ? "Turn Kelvin Off" : "Turn Kelvin On") { model.isEnabled.toggle() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Divider()
            Button("Zoom In") { model.stepZoom(1) }.keyboardShortcut("=", modifiers: .command)
            Button("Zoom Out") { model.stepZoom(-1) }.keyboardShortcut("-", modifiers: .command)
            Button("Reset Framing") { model.resetFraming() }.keyboardShortcut("0", modifiers: .command)
            Divider()
            Button(model.look.framing.mirrored ? "Don't Mirror" : "Mirror") { model.toggleMirror() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            Button("Reset Adjustments") { model.resetAdjustments() }
        }
    }
}
