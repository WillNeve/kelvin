import AppKit
import SwiftUI

/// Keeps Kelvin in the menu bar: the window's close and minimise buttons hide it (and the Dock
/// icon) instead of closing or minimising, and the menu bar brings it back.
final class WindowManager: NSObject {
    private weak var window: NSWindow?
    /// SwiftUI's way to recreate the window if it was really closed (e.g. File › Close).
    var reopen: (() -> Void)?

    var isWindowVisible: Bool { window?.isVisible == true }

    func adopt(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton] {
            window.standardWindowButton(kind)?.target = self
            window.standardWindowButton(kind)?.action = #selector(hide)
        }
    }

    @objc func hide() {
        window?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        if let window {
            window.makeKeyAndOrderFront(nil)
        } else {
            reopen?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Hands the hosting NSWindow to a callback once the view is in one.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { AccessorView(onWindow: onWindow) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class AccessorView: NSView {
        let onWindow: (NSWindow) -> Void

        init(onWindow: @escaping (NSWindow) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow(window) }
        }
    }
}
