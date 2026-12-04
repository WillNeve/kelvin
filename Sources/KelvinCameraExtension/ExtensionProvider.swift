import CoreMediaIO
import CoreVideo
import Foundation
import KelvinCore
import os

private let log = Logger(subsystem: "Kelvin.CameraExtension", category: "relay")

// MARK: Provider

final class ExtensionProvider: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private var device: RelayDevice!

    init(clientQueue: DispatchQueue?) {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        device = RelayDevice()
        do {
            try provider.addDevice(device.device)
        } catch {
            fatalError("Failed to add device: \(error.localizedDescription)")
        }
    }

    func connect(to client: CMIOExtensionClient) throws {}

    func disconnect(from client: CMIOExtensionClient) {}

    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let result = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) {
            result.manufacturer = VirtualCamera.manufacturer
        }
        return result
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
}

// MARK: Device

/// Owns both streams and moves frames from the input to the output on one serial queue.
final class RelayDevice: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private var output: RelayStream!
    private var input: RelayStream!

    private let queue = DispatchQueue(label: "kelvin.extension.relay", qos: .userInteractive)
    private let formatDescription: CMVideoFormatDescription
    private let frameDuration = CMTime(value: 1, timescale: CMTimeScale(VirtualCamera.frameRate))

    // Queue-confined state.
    private var timer: DispatchSourceTimer?
    private var latestFrame: CVPixelBuffer?
    private var latestFrameTime: TimeInterval = 0
    private var inputClient: CMIOExtensionClient?
    private var standbyFrame: CVPixelBuffer?
    private var sequence: UInt64 = 0

    override init() {
        var description: CMFormatDescription?
        CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: VirtualCamera.pixelFormat,
                                       width: Int32(VirtualCamera.width), height: Int32(VirtualCamera.height),
                                       extensions: nil, formatDescriptionOut: &description)
        formatDescription = description!
        super.init()

        device = CMIOExtensionDevice(localizedName: VirtualCamera.name, deviceID: VirtualCamera.deviceID,
                                     legacyDeviceID: VirtualCamera.deviceID.uuidString, source: self)
        let format = CMIOExtensionStreamFormat(formatDescription: formatDescription, maxFrameDuration: frameDuration,
                                               minFrameDuration: frameDuration, validFrameDurations: nil)
        output = RelayStream(kind: .output, format: format, frameDuration: frameDuration, device: self)
        input = RelayStream(kind: .input, format: format, frameDuration: frameDuration, device: self)
        output.stream = CMIOExtensionStream(localizedName: VirtualCamera.sourceStreamName, streamID: VirtualCamera.sourceStreamID,
                                            direction: .source, clockType: .hostTime, source: output)
        input.stream = CMIOExtensionStream(localizedName: VirtualCamera.sinkStreamName, streamID: VirtualCamera.sinkStreamID,
                                           direction: .sink, clockType: .hostTime, source: input)
        do {
            try device.addStream(output.stream)
            try device.addStream(input.stream)
        } catch {
            fatalError("Failed to add streams: \(error.localizedDescription)")
        }
        standbyFrame = makeStandbyFrame()
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel] }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let result = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) {
            result.transportType = 0x7669_7274 // kIOAudioDeviceTransportTypeVirtual, 'virt'
        }
        if properties.contains(.deviceModel) {
            result.model = VirtualCamera.model
        }
        return result
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    // MARK: Output: apps reading Kelvin Camera

    func outputStarted() {
        queue.async { [self] in
            log.info("output started")
            if timer == nil { startTimer() }
        }
    }

    func outputStopped() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            log.info("output stopped")
        }
    }

    /// The output runs on its own clock at exactly the advertised rate, re-stamping whichever
    /// frame is newest. Apps get a steady stream even if the camera behind Kelvin stutters,
    /// pauses or changes frame rate.
    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: frameDuration.seconds, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.emitFrame() }
        timer.resume()
        self.timer = timer
    }

    private func emitFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        let fresh = now - latestFrameTime < VirtualCamera.staleFrameInterval
        guard let buffer = fresh ? latestFrame : standbyFrame else { return }

        let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(duration: frameDuration, presentationTimeStamp: hostTime, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                              formatDescription: formatDescription, sampleTiming: &timing,
                                                              sampleBufferOut: &sample)
        guard status == noErr, let sample else { return }
        output.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: UInt64(hostTime.seconds * Double(NSEC_PER_SEC)))
    }

    // MARK: Input: frames from the Kelvin app

    func inputStarted(by client: CMIOExtensionClient?) {
        queue.async { [self] in
            inputClient = client
            log.info("input started")
            consumeNextFrame()
        }
    }

    func inputStopped() {
        queue.async { [self] in
            inputClient = nil
            latestFrame = nil
            log.info("input stopped")
        }
    }

    private func consumeNextFrame() {
        guard let client = inputClient else { return }
        input.stream.consumeSampleBuffer(from: client) { [weak self] sample, sequenceNumber, _, _, error in
            guard let self else { return }
            self.queue.async {
                guard self.inputClient === client else { return }
                if let sample, let image = CMSampleBufferGetImageBuffer(sample) {
                    self.latestFrame = image
                    self.latestFrameTime = ProcessInfo.processInfo.systemUptime
                    let hostTime = UInt64(CMClockGetTime(CMClockGetHostTimeClock()).seconds * Double(NSEC_PER_SEC))
                    self.input.stream.notifyScheduledOutputChanged(
                        CMIOExtensionScheduledOutput(sequenceNumber: sequenceNumber, hostTimeInNanoseconds: hostTime))
                    self.consumeNextFrame()
                } else {
                    // Nothing queued yet (or the app went away): look again shortly rather than spin.
                    if let error { log.debug("consume: \(error.localizedDescription)") }
                    self.queue.asyncAfter(deadline: .now() + .milliseconds(5)) { self.consumeNextFrame() }
                }
            }
        }
    }

    private func makeStandbyFrame() -> CVPixelBuffer? {
        guard let pool = FrameRenderer.makePool(width: VirtualCamera.width, height: VirtualCamera.height) else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        guard let buffer else { return nil }
        Artwork.standbyCard(into: buffer, title: "Kelvin Camera", message: "Turn on Kelvin to start the picture")
        FrameRenderer.tagAsRec709(buffer)
        return buffer
    }
}

// MARK: Streams

final class RelayStream: NSObject, CMIOExtensionStreamSource {
    enum Kind { case output, input }

    let kind: Kind
    var stream: CMIOExtensionStream!
    private let format: CMIOExtensionStreamFormat
    private let frameDuration: CMTime
    private unowned let device: RelayDevice
    private var client: CMIOExtensionClient?

    init(kind: Kind, format: CMIOExtensionStreamFormat, frameDuration: CMTime, device: RelayDevice) {
        self.kind = kind
        self.format = format
        self.frameDuration = frameDuration
        self.device = device
    }

    var formats: [CMIOExtensionStreamFormat] { [format] }

    var availableProperties: Set<CMIOExtensionProperty> {
        switch kind {
        case .output:
            return [.streamActiveFormatIndex, .streamFrameDuration]
        case .input:
            return [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize,
                    .streamSinkBuffersRequiredForStartup, .streamSinkBufferUnderrunCount, .streamSinkEndOfData]
        }
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let result = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { result.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { result.frameDuration = frameDuration }
        if properties.contains(.streamSinkBufferQueueSize) { result.sinkBufferQueueSize = 2 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { result.sinkBuffersRequiredForStartup = 1 }
        if properties.contains(.streamSinkBufferUnderrunCount) { result.sinkBufferUnderrunCount = 0 }
        if properties.contains(.streamSinkEndOfData) { result.sinkEndOfData = 0 }
        return result
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        // Only one format, so there's nothing a client can change.
    }

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        self.client = client
        return true
    }

    func startStream() throws {
        switch kind {
        case .output: device.outputStarted()
        case .input: device.inputStarted(by: client)
        }
    }

    func stopStream() throws {
        switch kind {
        case .output: device.outputStopped()
        case .input: device.inputStopped()
        }
    }
}
