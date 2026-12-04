import AVFoundation
import AppKit
import Combine
import KelvinCore

enum ProfilePrompt: Equatable {
    case create
    case rename(UUID)
}

/// The app's state, and the one place that decides when the physical camera runs.
final class AppModel: ObservableObject {
    // MARK: Cameras

    @Published private(set) var cameras: [CameraInfo] = []
    @Published private(set) var selectedCameraID: String?
    @Published private(set) var formatOptions: [CaptureFormatOption] = []
    /// The resolution the person chose; nil lets Kelvin pick.
    @Published private(set) var captureFormatID: String?
    @Published private(set) var cameraAccess: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)

    // MARK: Picture

    @Published var look: Look = .standard {
        didSet {
            guard look != oldValue else { return }
            engine.setLook(look)
            scheduleSave()
        }
    }

    @Published private(set) var sourceSize: CGSize?
    @Published private(set) var framesPerSecond: Double = 0
    @Published private(set) var isCapturing = false
    @Published private(set) var captureError: String?

    // MARK: Virtual camera

    @Published private(set) var virtualCamera = VirtualCameraOutput.Status()

    // MARK: Profiles

    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var activeProfileID: UUID?

    // MARK: Transient UI state
    // Kept here rather than in view @State, so it survives the window closing and reopening.

    @Published var profilePrompt: ProfilePrompt?
    @Published var profileNameDraft = ""
    @Published var confirmingProfileDelete = false
    @Published var confirmingReset = false
    @Published var expandedSections: Set<String> = ["Framing", "Light", "Color"]
    /// The on/off switch behind the menu bar icon. Off releases the camera (and its privacy
    /// light) and Kelvin Camera shows its standby card. Remembered across launches.
    @Published var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if demoImage == nil { store.isEnabled = isEnabled }
            updateDemand()
        }
    }

    /// A still shown instead of the live preview, for screenshots.
    @Published private(set) var demoImage: CGImage?

    let hardware: HardwareControls
    let extensionManager = ExtensionManager()
    let engine = CaptureEngine()
    let output = VirtualCameraOutput()
    private let store: SettingsStore

    /// The preview registers itself here; frames are enqueued on the main thread.
    weak var preview: PreviewLayerHost?

    private var devices: [AVCaptureDevice] = []
    private var saveWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []

    init(store: SettingsStore = SettingsStore(), demo: Bool = false) {
        self.store = store
        hardware = HardwareControls(store: store)
        profiles = store.profiles
        isEnabled = store.isEnabled
        if demo {
            loadDemo()
            return
        }

        // Forward nested objects' changes so views observing the model refresh.
        hardware.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &cancellables)
        extensionManager.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &cancellables)

        engine.onFrame = { [weak self] sample in
            self?.output.send(sample)
            DispatchQueue.main.async { self?.preview?.enqueue(sample) }
        }
        engine.onStats = { [weak self] stats in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.sourceSize != stats.sourceSize { self.sourceSize = stats.sourceSize }
                self.framesPerSecond = stats.framesPerSecond
            }
        }
        engine.onInterruption = { [weak self] message in self?.captureError = message }
        output.onStatusChange = { [weak self] status in
            guard let self else { return }
            virtualCamera = status
            if status.connected { extensionManager.noteVirtualCameraPresent() }
            updateDemand()
        }

        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.rescan()
            })
        }

        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.saveNow()
        })

        rescan()
        output.start()
        extensionManager.refresh()
        requestCameraAccess()
    }

    // MARK: Demand

    /// The camera runs whenever Kelvin is switched on. Starting it only while an app is actually
    /// reading Kelvin Camera is planned (see README › Coming soon).
    private func updateDemand() {
        let running = isEnabled && cameraAccess == .authorized && selectedCameraID != nil
        engine.setRunning(running)
        if isCapturing != running {
            isCapturing = running
            if !running { framesPerSecond = 0 }
        }
    }

    private func requestCameraAccess() {
        guard cameraAccess == .notDetermined else { return }
        AVCaptureDevice.requestAccess(for: .video) { _ in
            DispatchQueue.main.async {
                self.cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
                self.rescan()
            }
        }
    }

    func openCameraPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
    }

    // MARK: Cameras

    func rescan() {
        devices = CaptureDevices.discover()
        cameras = devices.map(CaptureDevices.info)
        let preferred = [selectedCameraID, store.selectedCameraID].compactMap { $0 }.first { id in cameras.contains { $0.id == id } }
        // A newly plugged-in external camera is usually the one the person wants.
        selectCamera(preferred ?? cameras.first(where: { $0.kind == .external })?.id ?? cameras.first?.id, remember: false)
    }

    func selectCamera(_ id: String?, remember: Bool = true) {
        if remember { store.selectedCameraID = id }
        if id != nil, id == selectedCameraID { return }
        saveNow()
        selectedCameraID = id
        sourceSize = nil
        let settings = id.map(store.deviceSettings) ?? DeviceSettings()
        captureFormatID = settings.captureFormat
        activeProfileID = settings.activeProfile.flatMap { id in profiles.contains { $0.id == id } ? id : nil }
        look = settings.look
        engine.setLook(look, animated: false)

        let device = id.flatMap(device(for:))
        formatOptions = device.map(CaptureDevices.formatOptions) ?? []
        if let captureFormatID, !formatOptions.contains(where: { $0.id == captureFormatID }) { self.captureFormatID = nil }
        engine.use(device, format: device.flatMap { CaptureDevices.format(for: $0, optionID: captureFormatID) })
        hardware.attach(captureDeviceID: id)
        updateDemand()
    }

    func setCaptureFormat(_ id: String?) {
        captureFormatID = id
        guard let device = selectedCameraID.flatMap(device(for:)) else { return }
        sourceSize = nil
        engine.use(device, format: CaptureDevices.format(for: device, optionID: id))
        scheduleSave()
    }

    var selectedCamera: CameraInfo? { cameras.first { $0.id == selectedCameraID } }

    private func device(for id: String) -> AVCaptureDevice? { devices.first { $0.uniqueID == id } }

    // MARK: Framing

    var geometry: FrameGeometry? { sourceSize.map(engine.renderer.geometry(forSource:)) }

    func setZoom(_ zoom: Double, anchor: CGPoint = CGPoint(x: 0.5, y: 0.5)) {
        guard let geometry else {
            look.framing.zoom = zoom.clamped(to: Framing.zoomRange)
            return
        }
        look.framing = look.framing.zoomed(to: zoom, anchor: anchor, in: geometry)
    }

    func zoom(by factor: Double, anchor: CGPoint) {
        setZoom(look.framing.zoom * factor, anchor: anchor)
    }

    func stepZoom(_ direction: Int) {
        let presets = Framing.zoomPresets
        let current = look.framing.zoom
        let next = direction > 0 ? presets.first { $0 > current + 0.01 } : presets.last { $0 < current - 0.01 }
        if let next { setZoom(next) }
    }

    func pan(by translation: CGVector) {
        guard let geometry else { return }
        look.framing = look.framing.panned(by: translation, in: geometry)
    }

    func setCenter(_ center: CGPoint) {
        var framing = look.framing
        framing.center = center
        look.framing = geometry.map { framing.clamped(in: $0) } ?? framing
    }

    func resetFraming() {
        let mirrored = look.framing.mirrored
        look.framing = Framing(mirrored: mirrored)
    }

    func toggleMirror() { look.framing.mirrored.toggle() }

    // MARK: Adjustments

    func setAdjustment(_ parameter: Adjustments.Parameter, _ value: Double) {
        look.adjustments[parameter] = value
    }

    func resetAdjustments() { look.adjustments = .neutral }

    func resetEverything() {
        look = .standard
        hardware.resetToDefaults()
    }

    // MARK: Profiles

    var activeProfile: Profile? { profiles.first { $0.id == activeProfileID } }

    /// Whether the picture has moved away from the loaded profile.
    var activeProfileEdited: Bool { activeProfile.map { $0.look != look } ?? false }

    func loadProfile(_ id: UUID) {
        guard let profile = profiles.first(where: { $0.id == id }) else { return }
        activeProfileID = id
        look = profile.look
        scheduleSave()
    }

    func saveToActiveProfile() {
        guard let i = profiles.firstIndex(where: { $0.id == activeProfileID }) else { return }
        profiles[i].look = look
        store.profiles = profiles
    }

    func deleteActiveProfile() {
        profiles.removeAll { $0.id == activeProfileID }
        activeProfileID = nil
        store.profiles = profiles
        scheduleSave()
    }

    func beginCreatingProfile() {
        profileNameDraft = "Profile \(profiles.count + 1)"
        profilePrompt = .create
    }

    func beginRenamingProfile() {
        guard let profile = activeProfile else { return }
        profileNameDraft = profile.name
        profilePrompt = .rename(profile.id)
    }

    func commitProfilePrompt() {
        let name = profileNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        switch profilePrompt {
        case .create:
            let profile = Profile(name: name.isEmpty ? "Profile \(profiles.count + 1)" : name, look: look)
            profiles.append(profile)
            activeProfileID = profile.id
        case .rename(let id):
            if !name.isEmpty, let i = profiles.firstIndex(where: { $0.id == id }) { profiles[i].name = name }
        case nil:
            break
        }
        profilePrompt = nil
        store.profiles = profiles
        scheduleSave()
    }

    // MARK: Persistence

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        guard demoImage == nil, let id = selectedCameraID else { return }
        store.setDeviceSettings(DeviceSettings(look: look, captureFormat: captureFormatID, activeProfile: activeProfileID), for: id)
    }

    // MARK: Demo

    /// A fixed state for screenshots: a colour chart standing in for the camera.
    private func loadDemo() {
        cameras = [CameraInfo(id: "demo", name: "HD Pro Webcam C920", kind: .external),
                   CameraInfo(id: "builtin", name: "MacBook Pro Camera", kind: .builtIn)]
        selectedCameraID = "demo"
        cameraAccess = .authorized
        isCapturing = true
        framesPerSecond = 30
        formatOptions = [CaptureFormatOption(width: 1920, height: 1080, maxFrameRate: 30),
                         CaptureFormatOption(width: 1280, height: 720, maxFrameRate: 30)]
        let chart = Artwork.colorChart(width: 1920, height: 1440)
        sourceSize = chart.extent.size
        var look = Look()
        look.framing = Framing(zoom: 1.25, center: CGPoint(x: 0.47, y: 0.5))
        look.adjustments.temperature = 5800
        look.adjustments.shadows = 0.25
        look.adjustments.contrast = 0.1
        self.look = look
        demoImage = engine.renderer.cgImage(from: chart, adjustments: look.adjustments, framing: look.framing)
        virtualCamera = VirtualCameraOutput.Status(connected: true)
        profiles = [Profile(name: "Desk", look: look), Profile(name: "Evening", look: .standard)]
        activeProfileID = profiles[0].id
        hardware.loadDemo()
        expandedSections = ["Framing", "Light", "Color"]
    }
}

/// Something that can show finished frames: the preview view.
protocol PreviewLayerHost: AnyObject {
    func enqueue(_ sample: CMSampleBuffer)
}
