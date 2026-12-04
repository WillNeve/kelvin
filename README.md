<img src="docs/icon.png" width="128" alt="Kelvin icon: an aperture with a blue-to-orange ring">

# Kelvin

**A webcam editor for macOS that publishes its picture as a virtual camera.**
Frame, zoom and colour-correct any camera in one window, then pick **Kelvin Camera** in Zoom,
Google Meet, FaceTime, OBS, or any other video app.

[![CI](https://github.com/WillNeve/kelvin/actions/workflows/ci.yml/badge.svg)](https://github.com/WillNeve/kelvin/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
![Swift](https://img.shields.io/badge/Swift-5.9%2B-orange)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)

> **Status — 0.1.0.** Preview, framing and adjustments are tested on real hardware. Kelvin Camera
> (the virtual camera) is fully implemented but still awaiting end-to-end verification on a
> team-signed build. See the [changelog](CHANGELOG.md).

![Kelvin's window: the live output on the left, framing and colour controls on the right](docs/screenshot.png)

## Why

Webcam "zoom" is rarely what it claims to be. On most USB webcams the hardware zoom is a
vendor-specific crop, and what it does depends on the resolution each app happens to ask for.
On many cameras one setting does nothing at 1080p but doubles the picture at 720p. Built-in
cameras have no zoom at all.

Kelvin does framing in software, against numbers you can check: **2× always shows exactly half
the width and height of the 1× view**, on every camera and at every resolution. Then it sends
the result to every app at once, through a real macOS camera.

## Features

- **Any camera in.** Works with built-in cameras, USB webcams and iPhone Continuity Camera.
- **Predictable framing.** Continuous 1–4× zoom with presets, plus drag-to-reframe, scroll or pinch
  to zoom about the pointer, and a map of what the camera sees. Changes glide instead of cutting.
- **Software adjustments that work on every camera.** Exposure, contrast, highlights, shadows,
  temperature and tint, saturation, sharpness and noise reduction, rendered on the GPU with
  Core Image.
- **Hardware controls when the camera has them.** For UVC webcams Kelvin also sets shutter, gain,
  anti-flicker, white balance and more inside the camera, over USB. It doesn't claim the device from macOS
  while doing so.
- **Virtual camera out.** "Kelvin Camera" sends a steady 1080p at 30 fps to any app through a
  CoreMediaIO camera extension.
- **Profiles.** Save a look ("Desk", "Evening") and apply it to any camera.
- **Lives in the menu bar.** Closing or minimising the window hides Kelvin to the menu bar, where
  Kelvin Camera keeps working. Click the icon to turn Kelvin on or off. When it's off, Kelvin isn't using
  your camera at all: the camera and its privacy light are off, and Kelvin Camera shows a standby card. Right-click for quick actions.

## Quick start

Requires macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`), or Xcode.

```sh
git clone https://github.com/WillNeve/kelvin.git
cd kelvin
make run
```

This builds `build/Kelvin.app` and opens it. Everything works straight away **except the virtual
camera**. macOS only loads camera extensions signed by an Apple developer team, so a plain build
runs in preview mode. The app says so and links back here.

## Virtual camera

To let other apps see Kelvin Camera, sign the build with your own Apple developer team. This is a
macOS rule for all virtual cameras, not something specific to Kelvin. You need an
[Apple Developer Program](https://developer.apple.com/programs/) membership.

**1. Certificates.** You need a *Developer ID Application* certificate (recommended: its profiles
don't need your Mac's serial number) or an *Apple Development* certificate in your login keychain.
Xcode › Settings › Accounts › Manage Certificates creates either.

**2. Identifiers.** In [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list),
register two macOS App IDs. Replace `com.yourname` with your own prefix:

| App ID | Capabilities |
|---|---|
| `com.yourname.kelvin` | System Extension, App Groups |
| `com.yourname.kelvin.camera-extension` | App Groups |

**3. Profiles.** Create a macOS provisioning profile for each App ID: *Developer ID*, or
*macOS App Development* with your Mac registered. Download both.

**4. Build and install.** Your team ID is on the [membership page](https://developer.apple.com/account#MembershipDetailsCard).

```sh
make install \
  TEAM_ID=ABCDE12345 \
  APP_ID=com.yourname.kelvin \
  APP_PROFILE=~/Downloads/Kelvin.provisionprofile \
  EXT_PROFILE=~/Downloads/Kelvin_Camera_Extension.provisionprofile
```

`make install` copies the app to `/Applications`, because macOS only installs camera extensions
from there, and opens it.

**5. Turn it on.** In Kelvin, click **Install Virtual Camera**. Then allow it under
System Settings › General › Login Items & Extensions › Camera Extensions. Choose **Kelvin Camera**
in your video app.

> The build script picks a signing certificate automatically. If you have several, set
> `SIGN_IDENTITY="Developer ID Application: Your Name (ABCDE12345)"`.

## Using Kelvin

| To | Do |
|---|---|
| Reframe | Drag the picture, or drag the frame in the Framing map |
| Zoom about a point | Scroll with a mouse, pinch on a trackpad, or ⌥-scroll |
| Zoom in steps | ⌘= and ⌘−, or the 1× / 1.5× / 2× / 3× / 4× presets |
| Reset framing | Double-click the picture, or ⌘0 |
| Reset one slider | Double-click its name |
| Mirror what others see | ⇧⌘M (most video apps already mirror your self-view, so leave this off) |
| Turn Kelvin on or off | Click the menu bar icon, use the switch by the Kelvin name, or ⇧⌘K |
| Switch camera, zoom or profile without the window | Right-click (or ⌃-click) the menu bar icon |
| Hide to the menu bar | Close or minimise the window, or ⌘M. Click the Dock or "Open Kelvin" to bring it back |

Kelvin remembers framing, adjustments and resolution per camera, and hardware settings per
camera model. It puts them back when the camera reconnects.

## How it works

```mermaid
flowchart LR
    cam["Physical camera<br/>(built-in, USB, iPhone)"] -->|AVCaptureSession| engine
    uvc["UVC controls<br/>(USB control transfers)"] -.->|exposure, white balance| cam
    subgraph app["Kelvin.app"]
        engine["CaptureEngine"] --> renderer["FrameRenderer<br/>crop · scale · adjust (Core Image, Metal)"]
        renderer --> preview["Preview"]
        renderer --> sink["VirtualCameraOutput"]
    end
    sink -->|"IOSurface frames via CMIO sink stream"| ext
    subgraph ext["Camera extension (sandboxed)"]
        relay["Relay at 1080p30<br/>standby card when idle"]
    end
    relay --> apps["Zoom · Meet · FaceTime · OBS …"]
```

**Decisions worth knowing about:**

- **All processing happens in the app, not the extension.** The extension is about 300 lines.
  It relays frames from its input ("sink") stream to its output stream on its own 30 fps clock,
  and shows a standby card when the app isn't feeding it. That keeps the sandboxed system
  extension small and hard to crash. It also means it never needs camera access, and the GPU work runs in a normal process.
- **Framing is pure maths with tests.** [`Framing`](Sources/KelvinCore/Framing.swift)
  resolves zoom, centre and mirroring to a crop rectangle for any source size. The tests check
  that zoom is exact for 4:3, 16:9 and ultrawide sources, that zooming keeps the point under the
  cursor still, and that the crop never leaves the picture.
- **Hardware zoom is pinned to its widest.** When Kelvin opens a UVC camera, it sets the
  camera's own zoom/pan/tilt to defaults. Software framing then always has the whole sensor.
- **Kelvin picks the capture format for detail.** Automatic chooses the format with the widest
  usable 16:9 area at 30 fps or more. Zooming in therefore crops real pixels for as long as it can. The
  Framing section says when the picture is being enlarged beyond them.
- **You decide when the camera runs.** The camera is on while Kelvin is switched on, and off
  when you switch it off from the menu bar or the app. Automatic start and stop is planned (see below).
- **Never reads itself.** Kelvin Camera is filtered out of the input list, so it can't create a
  feedback loop.

## Coming soon

- **Automatic camera.** Start the camera only while an app is actually reading Kelvin Camera, and
  stop it, privacy light and all, when the last one closes.
- **Verified 1.0.** Kelvin Camera tested end to end in Zoom, Meet and FaceTime on a signed build.

## Command line

The app binary doubles as a small CLI for scripting and debugging:

```sh
K=build/Kelvin.app/Contents/MacOS/Kelvin
$K --list                                          # cameras and their resolutions
$K --uvc                                           # every UVC control each USB camera reports
$K --snapshot out.png --zoom 2 --temperature 5600  # one processed frame from the camera
$K --snapshot out.png --chart --zoom 3             # same, from a built-in colour chart
$K --help
```

## Development

```sh
make test         # unit tests: framing maths, GPU rendering, colour, settings
make app          # build build/Kelvin.app (ad-hoc signed unless TEAM_ID is set)
make screenshot   # regenerate docs/screenshot.png from demo content
make help         # everything else
```

```
Sources/
  CUVC/                    C: USB Video Class control requests over IOKit
  KelvinCore/              Framing maths, adjustments, Core Image renderer, settings,
                           the app ↔ extension contract (testable, no UI)
  Kelvin/                  The app: capture, virtual camera client, extension installer, SwiftUI
  KelvinCameraExtension/   The CoreMediaIO camera extension
Packaging/                 Info.plist and entitlement templates, app icon
scripts/build-app.sh       Assembles, embeds and signs the bundle
Tests/KelvinCoreTests/     Swift Testing suites
```

Plain SwiftPM, with no Xcode project to keep in sync. Tests run with the Command Line Tools alone.

## Troubleshooting

**Kelvin Camera doesn't appear in my video app.** Check that Kelvin's sidebar says *ready*
or *live*. Then quit and reopen the video app: most apps only look for cameras at launch.

**"Allow Kelvin Camera" never goes away.** Open System Settings › General › Login Items &
Extensions › Camera Extensions and turn Kelvin on.

**Install fails with a signature error.** The App IDs, profiles and `APP_ID` must all match. The
extension's ID must be the app's ID plus `.camera-extension`. Check what was signed with
`codesign -d --entitlements - /Applications/Kelvin.app`.

**The picture is soft at high zoom.** Kelvin tells you when it's enlarging past the camera's real
pixels. Under Input, choose a higher resolution if the camera has one.

**Logs.** `log stream --predicate 'subsystem BEGINSWITH "Kelvin"'`

## Uninstall

Choose **Kelvin › Uninstall Virtual Camera…**, then quit Kelvin and delete it from Applications.
Settings live in `~/Library/Preferences/com.willneve.kelvin.plist`, or under your own `APP_ID`.

## License

[MIT](LICENSE)
