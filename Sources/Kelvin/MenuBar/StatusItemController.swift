import AppKit
import Combine
import KelvinCore

/// The menu bar icon. Click turns Kelvin on or off; right-click (or ⌃/⌥-click) opens quick actions.
///
/// An AppKit status item rather than SwiftUI's MenuBarExtra, which can't tell the two clicks apart.
final class StatusItemController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model: AppModel
    private let windows: WindowManager
    private var cancellable: AnyCancellable?
    private var refreshPending = false

    init(model: AppModel, windows: WindowManager) {
        self.model = model
        self.windows = windows
        super.init()
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        // objectWillChange fires before the change lands, so refresh on the next turn.
        cancellable = model.objectWillChange.sink { [weak self] in
            guard let self, !refreshPending else { return }
            refreshPending = true
            DispatchQueue.main.async {
                self.refreshPending = false
                self.refresh()
            }
        }
        refresh()
    }

    private func refresh() {
        guard let button = item.button else { return }
        let image = NSImage(systemSymbolName: "camera.aperture", accessibilityDescription: "Kelvin")
        image?.isTemplate = true
        button.image = image
        // Dimmed when off, the standard menu bar look for an inactive item.
        button.appearsDisabled = !model.isEnabled
        button.toolTip = "\(statusLine)\nClick to turn \(model.isEnabled ? "off" : "on") · Right-click for options"
        button.setAccessibilityLabel("Kelvin, \(model.isEnabled ? "on" : "off")")
    }

    private var statusLine: String {
        guard model.isEnabled else { return "Kelvin is off · not using your camera" }
        guard let camera = model.selectedCamera?.name else { return "Kelvin is on" }
        return "Kelvin is on · using \(camera)"
    }

    @objc private func clicked() {
        guard let event = NSApp.currentEvent else { return }
        let wantsMenu = event.type == .rightMouseUp || !event.modifierFlags.intersection([.control, .option]).isEmpty
        if wantsMenu {
            // Attach the menu only for this click, so a plain click stays a toggle.
            item.menu = makeMenu()
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            model.isEnabled.toggle()
        }
    }

    // MARK: Menu

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let status = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(action(model.isEnabled ? "Turn Kelvin Off" : "Turn Kelvin On") { [model] in model.isEnabled.toggle() })
        menu.addItem(.separator())

        if !model.cameras.isEmpty {
            menu.addItem(submenu("Camera", model.cameras.map { camera in
                action(camera.name, checked: camera.id == model.selectedCameraID) { [model] in model.selectCamera(camera.id) }
            }))
        }
        menu.addItem(submenu("Zoom", Framing.zoomPresets.map { zoom in
            let label = zoom == zoom.rounded() ? "\(Int(zoom))×" : "\(zoom)×"
            return action(label, checked: abs(model.look.framing.zoom - zoom) < 0.01) { [model] in model.setZoom(zoom) }
        }))
        if !model.profiles.isEmpty {
            menu.addItem(submenu("Profile", model.profiles.map { profile in
                action(profile.name, checked: profile.id == model.activeProfileID) { [model] in model.loadProfile(profile.id) }
            }))
        }
        menu.addItem(action("Mirror", checked: model.look.framing.mirrored) { [model] in model.toggleMirror() })
        menu.addItem(action("Reset Framing") { [model] in model.resetFraming() })

        menu.addItem(.separator())
        menu.addItem(action(windows.isWindowVisible ? "Show Kelvin" : "Open Kelvin") { [windows] in windows.show() })
        menu.addItem(action("Quit Kelvin", key: "q") { NSApp.terminate(nil) })
        return menu
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        items.forEach(menu.addItem)
        item.submenu = menu
        return item
    }

    private func action(_ title: String, checked: Bool = false, key: String = "", _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, keyEquivalent: key, handler: handler)
        item.state = checked ? .on : .off
        return item
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}
