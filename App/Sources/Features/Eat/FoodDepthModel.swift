import CoreImage
@preconcurrency import CoreML
import CoreVideo

/// Depth Anything V2 Small (Apache-2.0) as a Core ML model: relative depth from one camera image (D-048).
/// The output is disparity, known only up to an affine change, which `FoodDepthFusion` aligns with the table.
nonisolated enum FoodDepthModel {
    static let inputWidth = 518
    static let inputHeight = 392
    private static let context = CIContext()
    nonisolated(unsafe) private static let model: MLModel? = {
        guard let url = Bundle.main.url(forResource: "DepthAnythingV2SmallF16", withExtension: "mlmodelc") else { return nil }
        return try? MLModel(contentsOf: url, configuration: MLModelConfiguration())
    }()

    static var isAvailable: Bool { model != nil }

    /// Disparity resampled to `width` by `height`, in the same orientation as `image`. Nil if the model fails.
    static func disparity(of image: CIImage, width: Int, height: Int) -> [Float]? {
        guard let model else { return nil }
        var input: CVPixelBuffer?
        CVPixelBufferCreate(nil, inputWidth, inputHeight, kCVPixelFormatType_32BGRA, nil, &input)
        guard let input else { return nil }
        let fitted = image.transformed(
            by: CGAffineTransform(scaleX: CGFloat(inputWidth) / image.extent.width, y: CGFloat(inputHeight) / image.extent.height))
        context.render(fitted, to: input)
        guard
            let result = try? model.prediction(
                from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)])),
            let output = result.featureValue(for: "depth")?.imageBufferValue,
            CVPixelBufferGetPixelFormatType(output) == kCVPixelFormatType_OneComponent16Half
        else { return nil }
        CVPixelBufferLockBaseAddress(output, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(output, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(output) else { return nil }
        let sourceWidth = CVPixelBufferGetWidth(output)
        let sourceHeight = CVPixelBufferGetHeight(output)
        let stride = CVPixelBufferGetBytesPerRow(output) / MemoryLayout<UInt16>.size
        let bits = base.assumingMemoryBound(to: UInt16.self)
        func value(_ x: Int, _ y: Int) -> Float {
            Float(Float16(bitPattern: bits[min(y, sourceHeight - 1) * stride + min(x, sourceWidth - 1)]))
        }
        var out = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let sy = (Float(y) + 0.5) * Float(sourceHeight) / Float(height) - 0.5
            let y0 = max(0, Int(sy.rounded(.down)))
            let fy = max(0, sy - Float(y0))
            for x in 0..<width {
                let sx = (Float(x) + 0.5) * Float(sourceWidth) / Float(width) - 0.5
                let x0 = max(0, Int(sx.rounded(.down)))
                let fx = max(0, sx - Float(x0))
                let top = value(x0, y0) * (1 - fx) + value(x0 + 1, y0) * fx
                let bottom = value(x0, y0 + 1) * (1 - fx) + value(x0 + 1, y0 + 1) * fx
                out[y * width + x] = top * (1 - fy) + bottom * fy
            }
        }
        return out
    }
}
