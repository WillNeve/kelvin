import Foundation

/// Picture adjustments Kelvin applies in software, so they work the same on every camera,
/// including built-in ones that expose no hardware controls at all.
public struct Adjustments: Equatable, Sendable {
    public var exposure = 0.0
    public var contrast = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var temperature = Parameter.temperature.defaultValue
    public var tint = 0.0
    public var saturation = 0.0
    public var sharpness = 0.0
    public var noiseReduction = 0.0

    public init() {}

    public static let neutral = Adjustments()

    public var isNeutral: Bool { self == .neutral }

    public subscript(parameter: Parameter) -> Double {
        get { self[keyPath: parameter.keyPath] }
        set { self[keyPath: parameter.keyPath] = newValue.clamped(to: parameter.range) }
    }

    public enum Group: String, CaseIterable, Sendable {
        case light = "Light", color = "Color", detail = "Detail"

        public var parameters: [Parameter] { Parameter.allCases.filter { $0.group == self } }
    }

    public enum Parameter: String, CaseIterable, Sendable {
        case exposure, contrast, highlights, shadows, temperature, tint, saturation, sharpness, noiseReduction

        public var title: String {
            switch self {
            case .exposure: "Exposure"
            case .contrast: "Contrast"
            case .highlights: "Highlights"
            case .shadows: "Shadows"
            case .temperature: "Temperature"
            case .tint: "Tint"
            case .saturation: "Saturation"
            case .sharpness: "Sharpness"
            case .noiseReduction: "Noise reduction"
            }
        }

        public var group: Group {
            switch self {
            case .exposure, .contrast, .highlights, .shadows: .light
            case .temperature, .tint, .saturation: .color
            case .sharpness, .noiseReduction: .detail
            }
        }

        public var range: ClosedRange<Double> {
            switch self {
            case .exposure: -2...2
            case .contrast, .saturation: -1...1
            case .temperature: 2500...10000
            case .tint: -100...100
            case .highlights, .shadows, .sharpness, .noiseReduction: 0...1
            }
        }

        public var defaultValue: Double { self == .temperature ? 6500 : 0 }

        /// Whether the slider fills outward from the default rather than from the left edge.
        public var isBipolar: Bool { range.lowerBound < defaultValue }

        public func format(_ value: Double) -> String {
            switch self {
            case .exposure:
                return abs(value) < 0.005 ? "0 EV" : String(format: "%+.2f EV", value)
            case .temperature:
                return "\(Int((value / 50).rounded()) * 50) K"
            case .tint:
                let v = Int(value.rounded())
                return v == 0 ? "0" : String(format: "%+d", v)
            case .contrast, .saturation:
                let v = Int((value * 100).rounded())
                return v == 0 ? "0" : String(format: "%+d", v)
            case .highlights, .shadows, .sharpness, .noiseReduction:
                return "\(Int((value * 100).rounded()))"
            }
        }

        var keyPath: WritableKeyPath<Adjustments, Double> {
            switch self {
            case .exposure: \.exposure
            case .contrast: \.contrast
            case .highlights: \.highlights
            case .shadows: \.shadows
            case .temperature: \.temperature
            case .tint: \.tint
            case .saturation: \.saturation
            case .sharpness: \.sharpness
            case .noiseReduction: \.noiseReduction
            }
        }
    }
}

/// Stored as a dictionary keyed by parameter name, so settings saved by an older or newer
/// build still load: unknown keys are ignored and missing ones keep their defaults.
extension Adjustments: Codable {
    public init(from decoder: Decoder) throws {
        let values = try decoder.singleValueContainer().decode([String: Double].self)
        self.init()
        for parameter in Parameter.allCases {
            if let value = values[parameter.rawValue], value.isFinite { self[parameter] = value }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Dictionary(uniqueKeysWithValues: Parameter.allCases.map { ($0.rawValue, self[$0]) }))
    }
}
