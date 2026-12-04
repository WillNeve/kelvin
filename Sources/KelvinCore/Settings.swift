import Foundation

/// Everything that shapes the picture in software. A look moves freely between cameras.
public struct Look: Codable, Equatable, Sendable {
    public var adjustments: Adjustments
    public var framing: Framing

    public init(adjustments: Adjustments = .neutral, framing: Framing = .standard) {
        self.adjustments = adjustments
        self.framing = framing
    }

    public static let standard = Look()

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        adjustments = try c.decodeIfPresent(Adjustments.self, forKey: .adjustments) ?? .neutral
        framing = try c.decodeIfPresent(Framing.self, forKey: .framing) ?? .standard
    }
}

/// A named look the person saved.
public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var look: Look

    public init(id: UUID = UUID(), name: String, look: Look) {
        self.id = id
        self.name = name
        self.look = look
    }
}

/// What Kelvin remembers about one camera.
public struct DeviceSettings: Codable, Equatable, Sendable {
    public var look: Look
    /// A `CaptureFormatID` the person chose, or nil to let Kelvin pick.
    public var captureFormat: String?
    public var activeProfile: UUID?

    public init(look: Look = .standard, captureFormat: String? = nil, activeProfile: UUID? = nil) {
        self.look = look
        self.captureFormat = captureFormat
        self.activeProfile = activeProfile
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        look = try c.decodeIfPresent(Look.self, forKey: .look) ?? .standard
        captureFormat = try c.decodeIfPresent(String.self, forKey: .captureFormat)
        activeProfile = try c.decodeIfPresent(UUID.self, forKey: .activeProfile)
    }
}

/// Persistence, in one place so the storage layout is explicit and testable.
/// The keys are frozen: see docs/adr/0003-frozen-contracts.md.
public final class SettingsStore {
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private static func deviceKey(_ id: String) -> String { "device.\(id)" }
    private static func hardwareKey(_ id: String) -> String { "hardware.\(id)" }
    private static let profilesKey = "profiles"
    private static let selectedCameraKey = "selectedCamera"
    private static let enabledKey = "enabled"

    public func deviceSettings(for cameraID: String) -> DeviceSettings {
        defaults.data(forKey: Self.deviceKey(cameraID)).flatMap { try? decoder.decode(DeviceSettings.self, from: $0) }
            ?? DeviceSettings()
    }

    public func setDeviceSettings(_ settings: DeviceSettings, for cameraID: String) {
        if let data = try? encoder.encode(settings) { defaults.set(data, forKey: Self.deviceKey(cameraID)) }
    }

    /// Raw values for a camera's own (UVC) controls, keyed by control id; "<id>.auto" holds 0 or 1.
    public func hardwareValues(for cameraKey: String) -> [String: Int] {
        defaults.dictionary(forKey: Self.hardwareKey(cameraKey)) as? [String: Int] ?? [:]
    }

    public func setHardwareValues(_ values: [String: Int], for cameraKey: String) {
        defaults.set(values, forKey: Self.hardwareKey(cameraKey))
    }

    public var profiles: [Profile] {
        get { defaults.data(forKey: Self.profilesKey).flatMap { try? decoder.decode([Profile].self, from: $0) } ?? [] }
        set { if let data = try? encoder.encode(newValue) { defaults.set(data, forKey: Self.profilesKey) } }
    }

    /// Whether Kelvin is switched on; true until the person turns it off.
    public var isEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    public var selectedCameraID: String? {
        get { defaults.string(forKey: Self.selectedCameraKey) }
        set { defaults.set(newValue, forKey: Self.selectedCameraKey) }
    }
}
