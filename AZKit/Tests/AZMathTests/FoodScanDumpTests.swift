import AZModel
import Foundation
import Testing
import simd

@testable import AZMath

@Suite("Food scan dump")
struct FoodScanDumpTests {
    private func frame(_ seed: Float, metric: Bool) -> FoodScanFrame {
        var pose = simd_float4x4(simd_quatf(angle: 0.3 + seed, axis: simd_normalize(SIMD3(1, 2, 3))))
        pose.columns.3 = SIMD4(seed, 0.5, -0.25, 1)
        let n = 12 * 8
        let values = (0..<n).map { Float($0) * 0.01 + seed }
        return FoodScanFrame(
            cameraFromPlate: pose, intrinsics: SIMD4(20 + seed, 21, 6, 4), width: 12, height: 8,
            gray: (0..<n).map { UInt8($0 % 251) }, depth: metric ? values : [], chroma: [1, 2, 3],
            disparity: metric ? [] : values.map { -$0 })
    }

    @Test(arguments: [true, false])
    func roundTrip(metric: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "dump-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let dump = FoodScanDump(
            frames: [frame(0, metric: metric), frame(0.1, metric: metric)], radius: 0.12,
            outcome: .volume(MealVolume(lowMl: 400, highMl: 550, foodAreaCm2: 90)), jpeg: Data([0xFF, 0xD8, 1]))
        try dump.write(to: folder)
        let loaded = try FoodScanDump.load(from: folder)
        #expect(loaded.radius == 0.12)
        #expect(loaded.outcome == dump.outcome)
        #expect(loaded.jpeg == dump.jpeg)
        #expect(loaded.frames.count == 2)
        for (a, b) in zip(dump.frames, loaded.frames) {
            #expect(a.cameraFromPlate == b.cameraFromPlate)
            #expect(a.intrinsics == b.intrinsics)
            #expect(a.width == b.width && a.height == b.height)
            #expect(a.gray == b.gray && a.chroma == b.chroma && a.depth == b.depth && a.disparity == b.disparity)
        }
    }

    @Test func rejectionRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "dump-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FoodScanDump(frames: [frame(0, metric: true)], radius: 0.1, result: .failure(.floor), jpeg: nil).write(to: folder)
        #expect(try FoodScanDump.load(from: folder).outcome == .rejection(.floor))
    }

    /// Offline tuning: `FOOD_SCAN_DUMP=/path/to/FoodScans/<stamp> swift test --filter replay`. Skipped without it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FOOD_SCAN_DUMP"] != nil))
    func replay() throws {
        let path = try #require(ProcessInfo.processInfo.environment["FOOD_SCAN_DUMP"])
        let dump = try FoodScanDump.load(from: URL(fileURLWithPath: path))
        var d = FoodDepthFusion.Diagnostics()
        let result = FoodDepthFusion.evaluate(dump.frames, radius: dump.radius, diagnostics: &d)
        print("FOOD_SCAN radius=\(dump.radius) recorded=\(String(describing: dump.outcome))")
        print("FOOD_SCAN result=\(result)")
        print(
            "FOOD_SCAN frames=\(d.frameCount) metric=\(d.metric) reach=\(d.reach) aligned=\(d.aligned) refit=\(d.refit) "
                + "floor=\(String(describing: d.floorHeight)) unseen=\(String(describing: d.unseen)) ml=\(String(describing: d.ml)) "
                + "sigma=\(String(describing: d.sigma)) half=\(String(describing: d.half)) rejection=\(String(describing: d.rejection))")
    }
}
