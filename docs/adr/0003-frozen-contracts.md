# Contracts frozen at the first public release

These values are relied on outside the code and must not change: Kelvin Camera's device and
stream UUIDs (video apps remember the chosen camera by them), the extension bundle ID
`<app ID>.camera-extension` and Mach service name `<app group>.camera` (every builder registers
App IDs and provisioning profiles against them), and the `SettingsStore` keys (`device.*`,
`hardware.*`, `profiles`, `selectedCamera`, `enabled`), whose loss would silently discard people's
looks and profiles. The 1920×1080 30 fps output may gain formats but must keep that one. Evolve
stored data by adding fields with defaults, as `Adjustments`, `Framing` and `DeviceSettings`
already decode.
