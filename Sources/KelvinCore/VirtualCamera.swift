import CoreVideo
import Foundation

/// The contract between the app and the camera extension. Both read these, so they can't disagree.
/// The IDs and names here are frozen: see docs/adr/0003-frozen-contracts.md.
public enum VirtualCamera {
    public static let name = "Kelvin Camera"
    public static let manufacturer = "Kelvin"
    public static let model = "Kelvin Virtual Camera"

    /// Fixed so that apps remember "Kelvin Camera" as the chosen camera across launches and updates.
    public static let deviceID = UUID(uuidString: "1A208C5A-060C-47FF-A629-E52028FC1DF5")!
    public static let sourceStreamID = UUID(uuidString: "5B2CBCA9-A7F4-4E7F-AFA3-D53294197C15")!
    public static let sinkStreamID = UUID(uuidString: "0C86B91C-7C61-449B-A515-3B4370599396")!

    public static let sourceStreamName = "Kelvin Camera Output"
    public static let sinkStreamName = "Kelvin Camera Input"

    public static let width = 1920
    public static let height = 1080
    public static let frameRate = 30
    public static let pixelFormat = kCVPixelFormatType_32BGRA

    /// The extension's bundle identifier is always the app's with this suffix.
    public static let extensionBundleSuffix = ".camera-extension"

    public static func extensionBundleIdentifier(appBundleIdentifier: String) -> String {
        appBundleIdentifier + extensionBundleSuffix
    }

    /// How long the output keeps showing the last frame before switching to the standby card,
    /// e.g. while the person switches cameras.
    public static let staleFrameInterval: TimeInterval = 1.0
}
