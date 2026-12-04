import CoreMedia
import Foundation
import Testing
@testable import KelvinCore

@Suite("Settings")
struct SettingsTests {
    @Test("Adjustments survive a round trip")
    func adjustmentsRoundTrip() throws {
        var a = Adjustments()
        a.exposure = 0.7
        a.temperature = 4800
        a.noiseReduction = 0.3
        let decoded = try JSONDecoder().decode(Adjustments.self, from: try JSONEncoder().encode(a))
        #expect(decoded == a)
    }

    @Test("Settings from other versions load: unknown keys ignored, missing keys default, values clamped")
    func adjustmentsCompatibility() throws {
        let json = #"{"exposure": 9, "tint": -20, "futureSetting": 1}"#
        let a = try JSONDecoder().decode(Adjustments.self, from: Data(json.utf8))
        #expect(a.exposure == 2)
        #expect(a.tint == -20)
        #expect(a.temperature == 6500)
        #expect(a.contrast == 0)
    }

    @Test("Every parameter's default sits inside its range")
    func parameterTable() {
        for p in Adjustments.Parameter.allCases {
            #expect(p.range.contains(p.defaultValue))
            #expect(Adjustments.neutral[p] == p.defaultValue)
            #expect(!p.format(p.defaultValue).isEmpty)
        }
        #expect(Adjustments.Parameter.temperature.format(6512) == "6500 K")
        #expect(Adjustments.Parameter.exposure.format(0.5) == "+0.50 EV")
        #expect(Adjustments.Parameter.contrast.format(-0.25) == "-25")
    }

    @Test("Device settings and profiles persist")
    func store() throws {
        let suite = "kelvin.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)

        #expect(store.deviceSettings(for: "cam") == DeviceSettings())
        var settings = DeviceSettings()
        settings.look.framing = Framing(zoom: 2)
        settings.look.adjustments.saturation = 0.2
        settings.captureFormat = "1920x1080"
        store.setDeviceSettings(settings, for: "cam")
        #expect(SettingsStore(defaults: defaults).deviceSettings(for: "cam") == settings)

        let profile = Profile(name: "Desk", look: settings.look)
        store.profiles = [profile]
        #expect(SettingsStore(defaults: defaults).profiles == [profile])

        store.setHardwareValues(["warmth": 4000, "warmth.auto": 0], for: "046d:0821")
        #expect(store.hardwareValues(for: "046d:0821")["warmth"] == 4000)

        store.selectedCameraID = "abc"
        #expect(store.selectedCameraID == "abc")

        #expect(store.isEnabled, "Kelvin starts switched on")
        store.isEnabled = false
        #expect(!SettingsStore(defaults: defaults).isEnabled)
    }

    @Test("Virtual camera contract")
    func contract() {
        #expect(VirtualCamera.extensionBundleIdentifier(appBundleIdentifier: "com.example.kelvin") == "com.example.kelvin.camera-extension")
        #expect(Set([VirtualCamera.deviceID, VirtualCamera.sourceStreamID, VirtualCamera.sinkStreamID]).count == 3)
    }
}
