import AVFoundation
import AppKit
import SwiftUI

/// The live output, exactly as video apps receive it, with direct manipulation:
/// drag to reframe, scroll or pinch to zoom about the pointer, double-click to reset.
struct PreviewSurface: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> PreviewNSView {
        let view = PreviewNSView()
        view.onPan = { [weak model] in model?.pan(by: $0) }
        view.onZoom = { [weak model] factor, anchor in model?.zoom(by: factor, anchor: anchor) }
        view.onReset = { [weak model] in model?.resetFraming() }
        model.preview = view
        return view
    }

    func updateNSView(_ view: PreviewNSView, context: Context) {
        if model.preview !== view { model.preview = view }
    }
}

final class PreviewNSView: NSView, PreviewLayerHost {
    var onPan: ((CGVector) -> Void)?
    var onZoom: ((Double, CGPoint) -> Void)?
    var onReset: (() -> Void)?

    private let displayLayer = AVSampleBufferDisplayLayer()
    private var lastDrag: CGPoint?
    private let outputAspect = 16.0 / 9.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .black
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = .black
        layer?.addSublayer(displayLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }

    func enqueue(_ sample: CMSampleBuffer) {
        let renderer = displayLayer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
    }

    /// Where the 16:9 picture sits inside the view, letterboxed.
    private var pictureRect: CGRect {
        let b = bounds
        guard b.width > 0, b.height > 0 else { return b }
        if b.width / b.height > outputAspect {
            let w = b.height * outputAspect
            return CGRect(x: b.midX - w / 2, y: b.minY, width: w, height: b.height)
        }
        let h = b.width / outputAspect
        return CGRect(x: b.minX, y: b.midY - h / 2, width: b.width, height: h)
    }

    /// A point in the view as a position in the picture, 0...1 from the top-left.
    private func pictureFraction(_ point: CGPoint) -> CGPoint {
        let r = pictureRect
        return CGPoint(x: ((point.x - r.minX) / r.width).clamped(to: 0...1),
                       y: (1 - (point.y - r.minY) / r.height).clamped(to: 0...1))
    }

    // MARK: Input

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(pictureRect, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onReset?()
            return
        }
        lastDrag = convert(event.locationInWindow, from: nil)
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let last = lastDrag else { return }
        lastDrag = point
        let r = pictureRect
        // AppKit's y axis points up; the picture's points down.
        onPan?(CGVector(dx: (point.x - last.x) / r.width, dy: -(point.y - last.y) / r.height))
    }

    override func mouseUp(with event: NSEvent) {
        if lastDrag != nil { NSCursor.pop() }
        lastDrag = nil
    }

    override func scrollWheel(with event: NSEvent) {
        let anchor = pictureFraction(convert(event.locationInWindow, from: nil))
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.option) {
            // Two-finger trackpad scroll pans, like moving a photo around.
            let r = pictureRect
            onPan?(CGVector(dx: event.scrollingDeltaX / r.width, dy: event.scrollingDeltaY / r.height))
        } else {
            // A mouse wheel (or option-scroll) zooms about the pointer.
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.08
            onZoom?(exp(delta), anchor)
        }
    }

    override func magnify(with event: NSEvent) {
        onZoom?(1 + event.magnification, pictureFraction(convert(event.locationInWindow, from: nil)))
    }
}
