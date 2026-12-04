# All processing in the app; the camera extension only relays

The CoreMediaIO extension could capture and process the camera itself (working even with the app
closed), but it runs sandboxed as a system extension, where crashes are costly, GPU work and
debugging are awkward, and camera access needs its own permission. Instead the app captures,
renders on the GPU, and pushes finished IOSurface frames into the extension's sink stream; the
extension re-stamps the newest frame on its own 30 fps clock and shows a standby card when none
arrive. Consequence: Kelvin Camera only shows a live picture while Kelvin is running and on,
which is why closing the window hides Kelvin to the menu bar rather than quitting.
