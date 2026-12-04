import CoreMediaIO
import Foundation

// The camera extension runs as its own sandboxed process, launched by the system when any app
// looks at the list of cameras. It publishes one device, "Kelvin Camera", with two streams:
//
//   • an output stream that video apps read, at a steady 1080p30;
//   • an input ("sink") stream that the Kelvin app writes its edited frames into.
//
// All image processing happens in the app. The extension only relays frames, and shows a
// standby card when the app isn't sending any, so it stays small, simple and hard to crash.

let provider = ExtensionProvider(clientQueue: nil)
CMIOExtensionProvider.startService(provider: provider.provider)
CFRunLoopRun()
