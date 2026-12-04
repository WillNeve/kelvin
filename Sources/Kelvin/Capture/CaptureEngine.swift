import AVFoundation
import KelvinCore
import os
import QuartzCore

/// Reads the physical camera, renders every frame through the look, and hands the result on.
///
/// Threading: session changes run on `sessionQueue`, frames arrive and render on `frameQueue`,
/// and the look is shared between the main thread and `frameQueue` behind a lock.
final class CaptureEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Stats: Equatable {
        var sourceSize: CGSize
        var framesPerSecond: Double
    }

    let renderer = FrameRenderer()

    /// Called on the frame queue with each finished frame.
    var onFrame: ((CMSampleBuffer) -> Void)?
    /// Called on the frame queue about twice a second.
    var onStats: ((Stats) -> Void)?
    /// Called on the main queue when the session stops on its own.
    var onInterruption: ((String?) -> Void)?

    private let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "kelvin.capture.session")
    private let frameQueue = DispatchQueue(label: "kelvin.capture.frames", qos: .userInteractive)

    private struct Target { var look = Look.standard; var snap = true }
    private let target = OSAllocatedUnfairLock(initialState: Target())

    // Frame-queue state.
    private var shownFraming: Framing?
    private var lastSourceSize: CGSize = .zero
    private var lastFrameTime: CMTime?
    private var statsWindowStart: CFTimeInterval = 0
    private var statsFrames = 0
    private var outputFormat: CMVideoFormatDescription?

    // Session-queue state.
    private var device: AVCaptureDevice?
    private var format: AVCaptureDevice.Format?
    private var wantsRunning = false

    override init() {
        super.init()
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: frameQueue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }

        NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.onInterruption?(error?.localizedDescription)
            self?.restartIfWanted()
        }
    }

    // MARK: Control

    /// The look to render. Framing glides to its new value over a few frames unless `animated` is false.
    func setLook(_ look: Look, animated: Bool = true) {
        target.withLock {
            $0.look = look
            if !animated { $0.snap = true }
        }
    }

    /// Switches camera and format. Pass nil to release the camera.
    func use(_ device: AVCaptureDevice?, format: AVCaptureDevice.Format?) {
        sessionQueue.async { [self] in
            session.beginConfiguration()
            if self.device != device {
                session.inputs.forEach(session.removeInput)
                if let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                    session.addInput(input)
                }
                self.device = device
                target.withLock { $0.snap = true }
            }
            self.format = format
            session.commitConfiguration()
            if session.isRunning, let device, let format, (try? device.lockForConfiguration()) != nil {
                Self.apply(format, to: device)
                device.unlockForConfiguration()
            }
            updateRunning()
        }
    }

    func setRunning(_ running: Bool) {
        sessionQueue.async { [self] in
            wantsRunning = running
            updateRunning()
        }
    }

    private func restartIfWanted() {
        sessionQueue.asyncAfter(deadline: .now() + 1) { [self] in
            updateRunning()
        }
    }

    private func updateRunning() {
        let shouldRun = wantsRunning && !session.inputs.isEmpty
        if shouldRun, !session.isRunning {
            // On macOS the session picks its own format as it starts unless the device is
            // locked with the format already set, so hold the lock across the start.
            let locked = device.flatMap { (try? $0.lockForConfiguration()) != nil ? $0 : nil }
            if let locked, let format { Self.apply(format, to: locked) }
            session.startRunning()
            locked?.unlockForConfiguration()
        } else if !shouldRun, session.isRunning {
            session.stopRunning()
            frameQueue.async { self.lastFrameTime = nil }
        }
    }

    /// The device must already be locked for configuration.
    private static func apply(_ format: AVCaptureDevice.Format, to device: AVCaptureDevice) {
        device.activeFormat = format
        // Ask for 30 fps where the format allows it: it's what the virtual camera sends.
        let wanted = CMTime(value: 1, timescale: CMTimeScale(VirtualCamera.frameRate))
        if format.videoSupportedFrameRateRanges.contains(where: { $0.minFrameDuration <= wanted && wanted <= $0.maxFrameDuration }) {
            device.activeVideoMinFrameDuration = wanted
            device.activeVideoMaxFrameDuration = wanted
        }
    }

    // MARK: Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        let (look, snap) = target.withLock { t -> (Look, Bool) in
            defer { t.snap = false }
            return (t.look, t.snap)
        }
        let geometry = renderer.geometry(forSource: size)
        let goal = look.framing.clamped(in: geometry)
        var framing = goal
        if !snap, size == lastSourceSize, let shown = shownFraming, let last = lastFrameTime {
            // Exponential glide with a ~70 ms time constant: preset jumps look like a camera
            // operator's move instead of a cut, and slider drags stay responsive.
            let dt = max(0, min((time - last).seconds, 0.1))
            framing = shown.interpolated(toward: goal, by: 1 - exp(-dt / 0.07))
            if framing.isClose(to: goal) { framing = goal }
        }
        shownFraming = framing
        lastSourceSize = size
        lastFrameTime = time

        guard let rendered = renderer.render(pixelBuffer, adjustments: look.adjustments, framing: framing),
              let sample = makeSampleBuffer(rendered) else { return }
        onFrame?(sample)
        countFrame(size: size)
    }

    private func makeSampleBuffer(_ buffer: CVPixelBuffer) -> CMSampleBuffer? {
        if outputFormat == nil || !CMVideoFormatDescriptionMatchesImageBuffer(outputFormat!, imageBuffer: buffer) {
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &outputFormat)
        }
        guard let outputFormat else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(VirtualCamera.frameRate)),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                 formatDescription: outputFormat, sampleTiming: &timing, sampleBufferOut: &sample)
        if let sample, let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            // The preview should show each frame as it comes, not schedule it against a timebase.
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }

    private func countFrame(size: CGSize) {
        let now = CACurrentMediaTime()
        statsFrames += 1
        if statsWindowStart == 0 { statsWindowStart = now }
        let elapsed = now - statsWindowStart
        if elapsed >= 0.5 {
            onStats?(Stats(sourceSize: size, framesPerSecond: Double(statsFrames) / elapsed))
            statsFrames = 0
            statsWindowStart = now
        }
    }
}
