import AZModel
import Foundation
import simd

/// Everything `FoodDepthFusion.evaluate` received for one scan, so it can be rerun offline.
///
/// Layout of a dump folder: `manifest.json` (radius, outcome, per-frame pose, intrinsics and sizes), one raw
/// little-endian file per frame array (`frame-N-gray.u8`, `-chroma.u8`, `-depth.f32`, `-disparity.f32`, only the
/// ones the frame has) and `best.jpg` when a photo was kept.
public struct FoodScanDump: Sendable {
    public enum Outcome: Sendable, Equatable {
        case volume(MealVolume)
        case rejection(FoodDepthFusion.Rejection)
    }

    public var frames: [FoodScanFrame]
    public var radius: Float
    public var outcome: Outcome?
    public var jpeg: Data?

    public init(frames: [FoodScanFrame], radius: Float, outcome: Outcome? = nil, jpeg: Data? = nil) {
        self.frames = frames
        self.radius = radius
        self.outcome = outcome
        self.jpeg = jpeg
    }

    public init(frames: [FoodScanFrame], radius: Float, result: Result<MealVolume, FoodDepthFusion.Rejection>?, jpeg: Data?) {
        let outcome: Outcome? =
            switch result {
            case .success(let volume): .volume(volume)
            case .failure(let rejection): .rejection(rejection)
            case nil: nil
            }
        self.init(frames: frames, radius: radius, outcome: outcome, jpeg: jpeg)
    }

    private struct Manifest: Codable {
        struct Frame: Codable {
            var width: Int
            var height: Int
            /// `cameraFromPlate`, column major.
            var cameraFromPlate: [Float]
            /// fx, fy, cx, cy in pixels of this frame.
            var intrinsics: [Float]
        }
        var version = 1
        var radius: Float
        var frames: [Frame]
        var volume: MealVolume?
        var rejection: String?
        var hasJpeg: Bool
    }

    public func write(to folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var manifest = Manifest(radius: radius, frames: [], hasJpeg: jpeg != nil)
        switch outcome {
        case .volume(let volume): manifest.volume = volume
        case .rejection(let rejection): manifest.rejection = rejection.rawValue
        case nil: break
        }
        for (i, frame) in frames.enumerated() {
            let m = frame.cameraFromPlate
            manifest.frames.append(
                .init(
                    width: frame.width, height: frame.height,
                    cameraFromPlate: [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] },
                    intrinsics: [frame.intrinsics.x, frame.intrinsics.y, frame.intrinsics.z, frame.intrinsics.w]))
            try Data(frame.gray).write(to: folder.appending(path: "frame-\(i)-gray.u8"))
            if !frame.chroma.isEmpty { try Data(frame.chroma).write(to: folder.appending(path: "frame-\(i)-chroma.u8")) }
            if !frame.depth.isEmpty { try Self.bytes(frame.depth).write(to: folder.appending(path: "frame-\(i)-depth.f32")) }
            if !frame.disparity.isEmpty {
                try Self.bytes(frame.disparity).write(to: folder.appending(path: "frame-\(i)-disparity.f32"))
            }
        }
        if let jpeg { try jpeg.write(to: folder.appending(path: "best.jpg")) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: folder.appending(path: "manifest.json"))
    }

    public static func load(from folder: URL) throws -> FoodScanDump {
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: folder.appending(path: "manifest.json")))
        var frames: [FoodScanFrame] = []
        for (i, f) in manifest.frames.enumerated() {
            guard f.cameraFromPlate.count == 16, f.intrinsics.count == 4 else { throw CocoaError(.fileReadCorruptFile) }
            let c = f.cameraFromPlate
            let pose = simd_float4x4(
                SIMD4(c[0], c[1], c[2], c[3]), SIMD4(c[4], c[5], c[6], c[7]), SIMD4(c[8], c[9], c[10], c[11]),
                SIMD4(c[12], c[13], c[14], c[15]))
            func optional(_ name: String) -> Data? { try? Data(contentsOf: folder.appending(path: "frame-\(i)-\(name)")) }
            frames.append(
                FoodScanFrame(
                    cameraFromPlate: pose, intrinsics: SIMD4(f.intrinsics[0], f.intrinsics[1], f.intrinsics[2], f.intrinsics[3]),
                    width: f.width, height: f.height, gray: optional("gray.u8").map { [UInt8]($0) } ?? [],
                    depth: optional("depth.f32").map(floats) ?? [], chroma: optional("chroma.u8").map { [UInt8]($0) } ?? [],
                    disparity: optional("disparity.f32").map(floats) ?? []))
        }
        let outcome: Outcome? =
            if let volume = manifest.volume {
                .volume(volume)
            } else if let raw = manifest.rejection, let rejection = FoodDepthFusion.Rejection(rawValue: raw) {
                .rejection(rejection)
            } else {
                nil
            }
        let jpeg = manifest.hasJpeg ? try? Data(contentsOf: folder.appending(path: "best.jpg")) : nil
        return FoodScanDump(frames: frames, radius: manifest.radius, outcome: outcome, jpeg: jpeg)
    }

    private static func bytes(_ values: [Float]) -> Data {
        var out = Data(capacity: values.count * 4)
        for v in values { withUnsafeBytes(of: v.bitPattern.littleEndian) { out.append(contentsOf: $0) } }
        return out
    }

    private static func floats(_ data: Data) -> [Float] {
        let bytes = [UInt8](data)
        return (0..<bytes.count / 4).map { i in
            let raw = UInt32(bytes[4 * i]) | UInt32(bytes[4 * i + 1]) << 8 | UInt32(bytes[4 * i + 2]) << 16 | UInt32(bytes[4 * i + 3]) << 24
            return Float(bitPattern: raw)
        }
    }
}
