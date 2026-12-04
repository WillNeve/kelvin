import CoreImage
import CoreVideo
import Metal

/// Turns a camera frame into an output frame: crop and scale for the framing, then the
/// adjustments, all on the GPU through Core Image.
public final class FrameRenderer {
    public let outputSize: CGSize
    /// Webcams and video-call apps assume HD video colour, so render and tag frames as BT.709.
    public let colorSpace = CGColorSpace(name: CGColorSpace.itur_709)!

    private let context: CIContext
    private var pool: CVPixelBufferPool?

    public init(outputWidth: Int = VirtualCamera.width, outputHeight: Int = VirtualCamera.height) {
        outputSize = CGSize(width: outputWidth, height: outputHeight)
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .name: "Kelvin"]
        if let device = MTLCreateSystemDefaultDevice() {
            context = CIContext(mtlDevice: device, options: options)
        } else {
            context = CIContext(options: options)
        }
        pool = Self.makePool(width: outputWidth, height: outputHeight)
    }

    public func geometry(forSource size: CGSize) -> FrameGeometry {
        FrameGeometry(source: size, output: outputSize)
    }

    // MARK: Building the image

    /// The finished output image for `source`, with its extent exactly `outputSize` at the origin.
    public func image(from source: CIImage, adjustments: Adjustments, framing: Framing) -> CIImage {
        let extent = source.extent
        let geometry = geometry(forSource: extent.size)
        let crop = framing.pixelCropRect(in: geometry)
        // Core Image puts the origin bottom-left; the framing maths uses top-left.
        let origin = CGPoint(x: extent.minX + crop.minX, y: extent.maxY - crop.maxY)
        let scale = outputSize.height / crop.height
        let outputRect = CGRect(origin: .zero, size: outputSize)

        // Clamping first gives the scaler real pixels to read past the crop's edges, so the
        // border of the output doesn't fade to black.
        let margin = 8.0
        var image = source.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
            .cropped(to: CGRect(x: -margin, y: -margin, width: crop.width + 2 * margin, height: crop.height + 2 * margin))
            .applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: scale,
                kCIInputAspectRatioKey: (outputSize.width / crop.width) / scale,
            ])
            .cropped(to: outputRect)

        image = Self.apply(adjustments, to: image)

        if framing.mirrored {
            image = image.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -outputSize.width, y: 0))
        }
        return image.cropped(to: outputRect)
    }

    /// Light first, then colour, then detail, so sharpening works on the final tones.
    static func apply(_ a: Adjustments, to input: CIImage) -> CIImage {
        var image = input
        if a.exposure != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure])
        }
        if a.highlights != 0 || a.shadows != 0 {
            image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": 1 - 0.75 * a.highlights,
                "inputShadowAmount": a.shadows,
            ])
        }
        if a.temperature != Adjustments.Parameter.temperature.defaultValue || a.tint != 0 {
            // Like a raw developer's white balance: "the light was this colour", so a higher
            // temperature compensates for bluer light and the picture comes out warmer.
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: a.temperature, y: a.tint),
                "inputTargetNeutral": CIVector(x: 6500, y: 0),
            ])
        }
        if a.contrast != 0 || a.saturation != 0 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + 0.5 * a.contrast,
                kCIInputSaturationKey: 1 + a.saturation,
                kCIInputBrightnessKey: 0,
            ])
        }
        if a.noiseReduction != 0 {
            image = image.applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": 0.004 + 0.04 * a.noiseReduction,
                kCIInputSharpnessKey: 0,
            ])
        }
        if a.sharpness != 0 {
            image = image.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: a.sharpness, kCIInputRadiusKey: 1.6])
        }
        return image
    }

    // MARK: Rendering

    /// Renders a camera frame into a new IOSurface-backed BGRA buffer from a pool, ready to
    /// hand across processes to the camera extension.
    public func render(_ pixelBuffer: CVPixelBuffer, adjustments: Adjustments, framing: Framing) -> CVPixelBuffer? {
        render(CIImage(cvPixelBuffer: pixelBuffer), adjustments: adjustments, framing: framing)
    }

    public func render(_ source: CIImage, adjustments: Adjustments, framing: Framing) -> CVPixelBuffer? {
        guard let pool else { return nil }
        var output: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &output) == kCVReturnSuccess, let output else {
            return nil
        }
        let image = image(from: source, adjustments: adjustments, framing: framing)
        context.render(image, to: output, bounds: CGRect(origin: .zero, size: outputSize), colorSpace: colorSpace)
        Self.tagAsRec709(output)
        return output
    }

    /// A still of the output, for snapshots and tests.
    public func cgImage(from source: CIImage, adjustments: Adjustments, framing: Framing) -> CGImage? {
        let image = image(from: source, adjustments: adjustments, framing: framing)
        return context.createCGImage(image, from: CGRect(origin: .zero, size: outputSize),
                                     format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    public static func tagAsRec709(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    public static func makePool(width: Int, height: Int) -> CVPixelBufferPool? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: VirtualCamera.pixelFormat,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any],
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary,
                                attributes as CFDictionary, &pool)
        return pool
    }
}
