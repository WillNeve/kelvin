import CoreMediaIO
import KelvinCore
import os

private let log = Logger(subsystem: "Kelvin", category: "virtual-camera")

/// The app's end of the virtual camera: finds "Kelvin Camera" through the CoreMediaIO
/// hardware API and pushes finished frames into the extension's input (sink) stream.
final class VirtualCameraOutput {
    struct Status: Equatable {
        /// The extension is loaded and Kelvin is connected to its input.
        var connected = false
    }

    /// Called on the main queue whenever the status changes.
    var onStatusChange: ((Status) -> Void)?

    private let queue = DispatchQueue(label: "kelvin.virtual-camera")
    private var timer: DispatchSourceTimer?
    private var status = Status()

    // Queue-confined.
    private var deviceID: CMIOObjectID = 0
    private var sinkStreamID: CMIOStreamID = 0

    /// Touched from the frame queue on every frame, hence a lock rather than the queue.
    private let lock = NSLock()
    private var bufferQueue: CMSimpleQueue?

    private var isConnected: Bool { lock.withLock { bufferQueue != nil } }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0)
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.resume()
            self.timer = timer
        }
    }

    /// Hands a frame to the extension. Drops it if the extension hasn't taken the previous ones,
    /// so a stalled reader can never back up the camera.
    func send(_ sample: CMSampleBuffer) {
        lock.withLock {
            guard let queue = bufferQueue, CMSimpleQueueGetCount(queue) < CMSimpleQueueGetCapacity(queue) else { return }
            let element = Unmanaged.passRetained(sample).toOpaque()
            if CMSimpleQueueEnqueue(queue, element: element) != noErr {
                Unmanaged<CMSampleBuffer>.fromOpaque(element).release()
            }
        }
    }

    // MARK: Connection

    private func poll() {
        let device = Self.findDevice()
        if device != deviceID {
            disconnect()
            if let device { connect(to: device) }
        }
        let next = Status(connected: isConnected)
        if next != status {
            status = next
            DispatchQueue.main.async { self.onStatusChange?(next) }
        }
    }

    private func connect(to device: CMIOObjectID) {
        let streams = Self.array(device, kCMIODevicePropertyStreams, of: CMIOStreamID.self)
        let named = streams.map { ($0, Self.string($0, kCMIOObjectPropertyName)) }
        // Prefer the name; fall back to the order the extension adds them in (output, then input).
        guard let sink = named.first(where: { $0.1 == VirtualCamera.sinkStreamName })?.0 ?? (streams.count == 2 ? streams[1] : nil) else {
            log.error("Kelvin Camera has unexpected streams: \(named.map { $0.1 ?? "?" })")
            return
        }

        var queue: Unmanaged<CMSimpleQueue>?
        let copyStatus = CMIOStreamCopyBufferQueue(sink, { _, _, _ in }, nil, &queue)
        guard copyStatus == noErr, let queue else {
            log.error("CMIOStreamCopyBufferQueue failed: \(copyStatus)")
            return
        }
        let startStatus = CMIODeviceStartStream(device, sink)
        guard startStatus == noErr else {
            log.error("CMIODeviceStartStream failed: \(startStatus)")
            queue.release()
            return
        }
        deviceID = device
        sinkStreamID = sink
        let retained = queue.takeRetainedValue()
        lock.withLock { bufferQueue = retained }
        log.info("connected to Kelvin Camera")
    }

    private func disconnect() {
        guard deviceID != 0 else { return }
        lock.withLock { bufferQueue = nil }
        CMIODeviceStopStream(deviceID, sinkStreamID)
        deviceID = 0
        sinkStreamID = 0
        log.info("disconnected from Kelvin Camera")
    }

    // MARK: CoreMediaIO helpers

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func findDevice() -> CMIOObjectID? {
        let devices = array(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices, of: CMIOObjectID.self)
        return devices.first { string($0, kCMIODevicePropertyDeviceUID) == VirtualCamera.deviceID.uuidString }
            ?? devices.first { string($0, kCMIOObjectPropertyName) == VirtualCamera.name }
    }

    private static func array<T: FixedWidthInteger>(_ object: CMIOObjectID, _ selector: Int, of: T.Type) -> [T] {
        var address = address(selector)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var values = [T](repeating: 0, count: Int(size) / MemoryLayout<T>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, size, &used, &values) == noErr else { return [] }
        return Array(values.prefix(Int(used) / MemoryLayout<T>.size))
    }

    /// CoreMediaIO hands back CF objects retained ("copy" semantics), so take ownership.
    private static func string(_ object: CMIOObjectID, _ selector: Int) -> String? {
        var address = address(selector)
        guard CMIOObjectHasProperty(object, &address) else { return nil }
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, size, &used, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
