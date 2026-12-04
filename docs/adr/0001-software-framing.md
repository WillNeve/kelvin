# Framing in software, hardware zoom pinned to its widest

Webcam hardware zoom is a vendor-defined crop whose effect depends on the resolution each app
requests (a Logitech C910 doubles at 720p and does nothing at 1080p), and built-in cameras have
none. Kelvin therefore does all zoom, pan and mirroring in software against a pure, tested model
(`Framing`), and on opening a UVC camera sets its own zoom to the minimum and pan/tilt to their
defaults so the software always starts from the whole sensor. The cost is that zooming enlarges
pixels instead of using any optical or sensor-level crop; Kelvin offsets this by capturing at the
format with the widest usable 16:9 area and telling the user when the picture is being enlarged.
