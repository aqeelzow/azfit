import AZModel
import Foundation
import simd

/// Coordinates are metres in the plate frame (y up). Camera looks down negative z, image y points down.
public struct FoodScanFrame: Sendable {
    public let cameraFromPlate: simd_float4x4
    public let intrinsics: SIMD4<Float>
    public let width: Int
    public let height: Int
    /// Interleaved Cb, Cr at half resolution on both axes. Unused by the depth fusion.
    public let chroma: [UInt8]
    /// Unused by the depth fusion; kept so a caller can pick its sharpest frame.
    public let gray: [UInt8]
    /// Optical axis depth in metres, registered to the frame. Invalid samples are zero. LiDAR phones only.
    public let depth: [Float]
    /// Relative depth from a monocular model, registered to the frame. Larger means closer, and it is only
    /// known up to an affine change of inverse depth, which `FoodDepthFusion` recovers from the plate plane.
    public let disparity: [Float]

    public init(
        cameraFromPlate: simd_float4x4, intrinsics: SIMD4<Float>, width: Int, height: Int, gray: [UInt8], depth: [Float],
        chroma: [UInt8] = [], disparity: [Float] = []
    ) {
        self.cameraFromPlate = cameraFromPlate
        self.intrinsics = intrinsics
        self.width = width
        self.height = height
        self.chroma = chroma
        self.gray = gray
        self.depth = depth
        self.disparity = disparity
    }
}

public enum FoodHeightMap {
    /// Food volume as a range, from per-frame depth fused into one height map over the plate. Nil when the
    /// scan can't be trusted.
    public static func measure(frames: [FoodScanFrame], radius: Float) -> MealVolume? {
        FoodDepthFusion.measure(frames, radius: radius)
    }
}
