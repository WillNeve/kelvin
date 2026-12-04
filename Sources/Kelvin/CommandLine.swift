import AVFoundation
import AppKit
import CUVC
import KelvinCore
import SwiftUI
import UniformTypeIdentifiers

/// Developer and scripting tools, run as `Kelvin.app/Contents/MacOS/Kelvin <command>`.
enum CommandLineTool {
    static let usage = """
    Usage: Kelvin [command]

    With no command, Kelvin opens normally.

    Commands:
      --list                    List cameras and the resolutions they offer
      --uvc                     Print every UVC hardware control each USB camera reports
      --snapshot <file.png>     Render one output frame to a PNG
          --camera <text>       Camera whose name or ID contains <text> (default: first)
          --chart               Use a built-in colour chart instead of a camera
          --zoom <z>            Zoom, \(Framing.zoomRange.lowerBound)–\(Framing.zoomRange.upperBound)
          --center <x,y>        Centre of the frame in the source, 0–1 from the top-left
          --mirror              Flip left to right
          --<adjustment> <v>    Any of: \(Adjustments.Parameter.allCases.map(\.rawValue).joined(separator: ", "))
      --render-ui <file.png>    Render the window with demo content (for screenshots)
      --version                 Print the version
      --help                    Show this help
    """

    /// Runs a command and exits, or returns if there's no command and the app should launch.
    static func runIfRequested(_ arguments: [String] = CommandLine.arguments) {
        let args = Array(arguments.dropFirst()).filter { !$0.hasPrefix("-NS") && !$0.hasPrefix("-Apple") }
        guard let command = args.first, command.hasPrefix("--") else { return }
        setvbuf(stdout, nil, _IONBF, 0)
        switch command {
        case "--help", "-h": print(usage)
        case "--version": print(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development build")
        case "--list": listCameras()
        case "--uvc", "--dump": dumpUVC()
        case "--snapshot": snapshot(Array(args.dropFirst()))
        case "--render-ui": renderUI(Array(args.dropFirst()))
        default:
            fail("Unknown command \(command)\n\n\(usage)")
        }
        exit(0)
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }

    // MARK: Commands

    private static func listCameras() {
        let devices = CaptureDevices.discover()
        if devices.isEmpty { print("No cameras found.") }
        let uvc = UVCCamera.connected()
        for device in devices {
            let hardware = UVCCamera.matching(captureDeviceID: device.uniqueID, in: uvc) != nil ? "  [UVC controls]" : ""
            print("\(device.localizedName)  (\(device.uniqueID))\(hardware)")
            let auto = CaptureDevices.format(for: device, optionID: nil).map {
                let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return "\(d.width)x\(d.height)"
            }
            for option in CaptureDevices.formatOptions(for: device) {
                print("    \(option.label)\(option.id == auto ? "   ← automatic" : "")")
            }
        }
    }

    private static func dumpUVC() {
        let cameras = UVCCamera.connected()
        if cameras.isEmpty { print("No UVC cameras found.") }
        for camera in cameras {
            print(String(format: "%@ (%04x:%04x @ 0x%08x)", camera.name, camera.vid, camera.pid, camera.location))
            for spec in ControlSpec.all {
                func show(_ request: Int32) -> String { camera.read(spec, request: request).map(String.init) ?? "-" }
                var line = "  \(spec.id): cur \(show(UVC_GET_CUR)) min \(show(UVC_GET_MIN)) max \(show(UVC_GET_MAX))"
                    + " step \(show(UVC_GET_RES)) default \(show(UVC_GET_DEF))"
                if let auto = camera.readAuto(spec) { line += " auto \(auto)" }
                print(line)
            }
        }
    }

    private static func snapshot(_ args: [String]) {
        guard let path = args.first, !path.hasPrefix("--") else { fail("--snapshot needs an output file") }
        var options = Array(args.dropFirst())
        func value(_ flag: String) -> String? {
            guard let i = options.firstIndex(of: flag), i + 1 < options.count else { return nil }
            defer { options.removeSubrange(i...(i + 1)) }
            return options[i + 1]
        }
        func flag(_ flag: String) -> Bool {
            guard let i = options.firstIndex(of: flag) else { return false }
            options.remove(at: i)
            return true
        }

        var look = Look()
        if let zoom = value("--zoom").flatMap(Double.init) { look.framing.zoom = zoom }
        if let center = value("--center") {
            let parts = center.split(separator: ",").compactMap { Double($0) }
            guard parts.count == 2 else { fail("--center takes x,y") }
            look.framing.center = CGPoint(x: parts[0], y: parts[1])
        }
        look.framing.mirrored = flag("--mirror")
        for parameter in Adjustments.Parameter.allCases {
            if let v = value("--\(parameter.rawValue)").flatMap(Double.init) { look.adjustments[parameter] = v }
        }
        let useChart = flag("--chart")
        let cameraQuery = value("--camera")
        if let extra = options.first { fail("Unknown option \(extra)") }

        let renderer = FrameRenderer()
        let write = { (source: CIImage) in
            guard let image = renderer.cgImage(from: source, adjustments: look.adjustments, framing: look.framing) else {
                fail("Rendering failed")
            }
            let url = URL(fileURLWithPath: path)
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                fail("Can't write \(path)")
            }
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
            let crop = look.framing.pixelCropRect(in: renderer.geometry(forSource: source.extent.size))
            print("Wrote \(path): source \(Int(source.extent.width))x\(Int(source.extent.height)), "
                + "crop \(Int(crop.width))x\(Int(crop.height)) at (\(Int(crop.minX)), \(Int(crop.minY))), output 1920x1080")
        }

        if useChart {
            write(Artwork.colorChart())
            return
        }
        let devices = CaptureDevices.discover()
        let device = cameraQuery.map { q in
            devices.first { $0.localizedName.localizedCaseInsensitiveContains(q) || $0.uniqueID.localizedCaseInsensitiveContains(q) }
        } ?? devices.first
        guard let device else { fail("No matching camera. Try --list, or --chart for a test image.") }
        let grabber = FrameGrabber(device: device) { write($0); exit(0) }
        grabber.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { fail("Timed out waiting for \(device.localizedName)") }
        RunLoop.main.run()
    }

    private static func renderUI(_ args: [String]) {
        guard let path = args.first else { fail("--render-ui needs an output file") }
        MainActor.assumeIsolated {
            NSApplication.shared.setActivationPolicy(.prohibited)
            let model = AppModel(store: SettingsStore(defaults: UserDefaults(suiteName: "kelvin.render-ui")!), demo: true)
            let size = NSSize(width: 1280, height: 860)
            let view = NSHostingView(rootView: ContentView(model: model).frame(width: size.width, height: size.height))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fail("Can't render") }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { fail("Can't encode PNG") }
            do { try png.write(to: URL(fileURLWithPath: path)) } catch { fail("Can't write \(path): \(error.localizedDescription)") }
            print("Wrote \(path)")
        }
    }
}

/// Opens a camera, lets auto-exposure settle for a moment, and hands back one frame.
private final class FrameGrabber: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let device: AVCaptureDevice
    private let completion: (CIImage) -> Void
    private var frames = 0

    init(device: AVCaptureDevice, completion: @escaping (CIImage) -> Void) {
        self.device = device
        self.completion = completion
    }

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else { CommandLineTool.fail("Camera access denied. Allow your terminal under System Settings › Privacy & Security › Camera.") }
            self.configure()
        }
    }

    private func configure() {
        guard let input = try? AVCaptureDeviceInput(device: device) else { CommandLineTool.fail("Can't open \(device.localizedName)") }
        session.addInput(input)
        if let format = CaptureDevices.format(for: device, optionID: nil), (try? device.lockForConfiguration()) != nil {
            device.activeFormat = format
            device.unlockForConfiguration()
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "kelvin.snapshot"))
        session.addOutput(output)
        session.startRunning()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frames += 1
        guard frames == 30, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        DispatchQueue.main.async { self.completion(image) }
    }
}
