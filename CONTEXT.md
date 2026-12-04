# Kelvin

A Mac app that reads a physical camera, lets the person frame and adjust the picture, and
publishes the result to other apps as a virtual camera.

## Language

### The switch

**On / Off**:
Whether Kelvin is using the physical camera. Off means the camera is released, its privacy light is out, and no frames are produced.
_Avoid_: Paused, running, enabled, monitoring, passthrough

**Standby card**:
The still picture Kelvin Camera shows other apps whenever Kelvin isn't sending frames (off, quit, or between cameras).
_Avoid_: Placeholder, offline screen

### Cameras

**Camera**:
The physical camera Kelvin reads: built-in, USB, or iPhone via Continuity Camera.
_Avoid_: Input, source device, webcam (in UI copy)

**Kelvin Camera**:
The virtual camera other apps choose to receive Kelvin's picture.
_Avoid_: Virtual cam, output device, the extension (in UI copy)

**Hardware controls**:
Settings applied inside a USB camera itself (shutter, gain, white balance…), before Kelvin sees the picture.
_Avoid_: UVC settings (in UI copy), camera settings

### The picture

**Framing**:
Which part of the camera's picture becomes the output: zoom, centre and mirroring.
_Avoid_: Crop settings, PTZ

**Zoom**:
How much of the 1× view the output shows; 2× is exactly half its width and height, on every camera.
_Avoid_: Magnification, digital zoom level

**Adjustments**:
The software picture changes: exposure, contrast, highlights, shadows, temperature, tint, saturation, sharpness, noise reduction.
_Avoid_: Filters, effects, color settings

**Look**:
A **Framing** together with **Adjustments**: everything that shapes the picture in software.
_Avoid_: Preset, style, settings

**Profile**:
A named, saved **Look** that can be applied to any **Camera**.
_Avoid_: Preset, scene

## Relationships

- Kelvin reads exactly one **Camera** at a time and publishes to one **Kelvin Camera**.
- A **Look** is remembered per **Camera**; a **Profile** is shared by all of them.
- **Hardware controls** are remembered per camera model and are never part of a **Profile**.
- When Kelvin is **Off**, every app reading **Kelvin Camera** sees the **Standby card**.
- Kelvin never turns **On** by itself: the switch is remembered across launches, and any future automatic behaviour may only turn it on for an app that is asking for **Kelvin Camera**.

## Example dialogue

> **Dev:** "If someone turns Kelvin **off** during a call, does the call drop?"
> **Domain expert:** "No. **Kelvin Camera** stays selected in the call app and shows the **standby card**. The **camera** itself is released, so its light goes out."
> **Dev:** "And when they turn it back **on**, do they get their **profile** back?"
> **Domain expert:** "They get the same **look** they had: turning Kelvin off never changes the **framing** or **adjustments**."

## Flagged ambiguities

- "Pause / resume", "monitoring" and "passthrough" were all used for the switch. Resolved: it is **On / Off**. "Paused" was rejected because it can suggest the camera is still open.
- "Camera" can mean the physical device or **Kelvin Camera**. Resolved: in UI copy "camera" alone always means the physical one.
