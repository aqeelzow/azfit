import AZModel
import Foundation
import Testing
import simd

@testable import AZMath

/// Ray casts independent camera images of an analytic box or half ellipsoid.
private func render(dome: Bool, tilted: Bool, noise: Bool, depth: Bool, count: Int = 5) -> [FoodScanFrame] {
    var rng = ScanRandom(state: UInt64(count) &* 31 &+ (dome ? 5 : 9))
    let w = 160
    let f: Float = 205
    let angle: Float = tilted ? 0.17 : 0
    let camRotation = simd_quatf(angle: -.pi / 2 + angle, axis: SIMD3(1, 0, 0))
    return (0..<count).map { i in
        let origin = SIMD3<Float>((Float(i) - Float(count - 1) / 2) * (depth ? 0.03 : 0.05), 0.48, 0.48 * tan(angle))
        var pose = simd_float4x4(camRotation)
        pose.columns.3 = SIMD4(origin, 1)
        var gray = [UInt8]()
        var depths = [Float]()
        for y in 0..<w {
            for x in 0..<w {
                let ray = camRotation.act(SIMD3((Float(x) - 80) / f, (80 - Float(y)) / f, -1))
                var t = (0.004 - origin.y) / ray.y
                if dome {
                    let o = (origin - SIMD3(0, 0.004, 0)) / SIMD3<Float>(0.06, 0.048, 0.06)
                    let d = ray / SIMD3<Float>(0.06, 0.048, 0.06)
                    let b = simd_dot(o, d)
                    let a = simd_dot(d, d)
                    let disc = b * b - a * (simd_dot(o, o) - 1)
                    if disc >= 0 { t = min(t, (-b - sqrt(disc)) / a) }
                } else {
                    let a = (SIMD3<Float>(-0.05, 0.004, -0.05) - origin) / ray
                    let b = (SIMD3<Float>(0.05, 0.044, 0.05) - origin) / ray
                    let near = simd_min(a, b).max()
                    let far = simd_max(a, b).min()
                    if near <= far { t = min(t, near) }
                }
                let p = origin + t * ray
                let n = noise ? Float((x * 7 + y * 13 + i) % 7 - 3) : 0
                gray.append(UInt8(clamping: Int(125 + 50 * sin(700 * p.x + 190 * p.z) + 48 * cos(510 * p.z - 140 * p.x) + n)))
                depths.append(t + n * 0.0007)
            }
        }
        // A depth model sees the true scene: inverse depth along the optical axis.
        let model = depth ? [] : simulatedDepthModel(inverseDepth: depths.map { 1 / $0 }, width: w, height: w, rng: &rng)
        return FoodScanFrame(
            cameraFromPlate: pose.inverse, intrinsics: SIMD4(f, f, 80, 80), width: w, height: w, gray: gray, depth: depth ? depths : [],
            disparity: model)
    }
}

@Test func foodScanGeometry() throws {
    // LiDAR depth is metric: a box and a dome, flat and tilted, with noise.
    for (dome, tilt, noise) in [(false, false, false), (true, false, false), (true, true, true)] {
        let frames = render(dome: dome, tilted: tilt, noise: noise, depth: true)
        let volume = try #require(FoodHeightMap.measure(frames: frames, radius: 0.12))
        let expected = dome ? 2 * Double.pi * 60 * 60 * 48 / 3000 : 400
        print(
            "food scan dome=\(dome) tilted=\(tilt) noise=\(noise) depth=true: \(volume.lowMl)...\(volume.highMl) ml, expected \(expected)")
        #expect(volume.lowMl <= expected && volume.highMl >= expected)
        #expect(FoodHeightMap.measure(frames: [frames[0], frames[0], frames[0]], radius: 0.12) == nil)
        #expect(FoodHeightMap.measure(frames: Array(frames.prefix(2)), radius: 0.12) == nil)
    }
    // Camera only: simulated depth-model frames of rendered plates with known volume.
    for (scene, seed) in [(FoodScanScene.mound, 0), (.slab, 1), (.pair, 1)] {
        let sample = FoodScanSceneRender(scene, seed: UInt64(seed), heldOut: false)
        let volume = try #require(FoodHeightMap.measure(frames: sample.frames(), radius: sample.radius))
        print("food scan \(scene.rawValue) camera only: \(volume.lowMl)...\(volume.highMl) ml, truth \(sample.truthMl)")
        #expect(volume.lowMl <= sample.truthMl && volume.highMl >= sample.truthMl)
    }
}

@Test func foodScanRejectsUnusableFrames() {
    let frames = render(dome: false, tilted: false, noise: false, depth: false, count: 8)
    // Pixels only: no depth of either kind.
    let grayOnly = frames.map {
        FoodScanFrame(
            cameraFromPlate: $0.cameraFromPlate, intrinsics: $0.intrinsics, width: $0.width, height: $0.height, gray: $0.gray, depth: [])
    }
    #expect(FoodHeightMap.measure(frames: grayOnly, radius: 0.12) == nil)
    // A camera that never moved, and too few views for a model.
    #expect(FoodHeightMap.measure(frames: Array(repeating: frames[0], count: 8), radius: 0.12) == nil)
    #expect(FoodHeightMap.measure(frames: Array(frames.prefix(5)), radius: 0.12) == nil)
    // Depth that is the same everywhere cannot be aligned to the table.
    let flat = frames.map {
        FoodScanFrame(
            cameraFromPlate: $0.cameraFromPlate, intrinsics: $0.intrinsics, width: $0.width, height: $0.height, gray: $0.gray, depth: [],
            disparity: [Float](repeating: 0.5, count: $0.gray.count))
    }
    #expect(FoodHeightMap.measure(frames: flat, radius: 0.12) == nil)
}

@Test func foodAlignmentRecoversAffineAndIgnoresClutter() throws {
    var rng = ScanRandom(state: 11)
    var anchors: [FoodDepthFusion.Anchor] = []
    for _ in 0..<1500 {
        let p = rng.sample(-1.5, 1.5)
        var w = 2.2 * p + 3.1
        // A quarter of the table is covered by clutter at the wrong depth.
        if rng.unit() < 0.25 { w += rng.sample(0.5, 2) }
        anchors.append(.init(p: p, u: rng.sample(-1, 1), v: rng.sample(-1, 1), w: w + (rng.unit() - 0.5) * 0.02))
    }
    let (mapping, quality) = try #require(FoodDepthFusion.fit(anchors, warp: false, start: nil, ridge: 0))
    #expect(abs(mapping.c[0] - 2.2) < 0.03 && abs(mapping.c[3] - 3.1) < 0.03)
    #expect(quality < 0.01)
}

@Test func foodVolumeWireCompatibility() throws {
    struct Legacy: Codable {
        let photo: Data
        let mediaType: MealPhotoRequest.MediaType
    }
    let enc = JSONEncoder()
    enc.keyEncodingStrategy = .convertToSnakeCase
    let dec = JSONDecoder()
    dec.keyDecodingStrategy = .convertFromSnakeCase
    let old = Legacy(photo: Data([1]), mediaType: .jpeg)
    #expect(try dec.decode(MealPhotoRequest.self, from: enc.encode(old)).volume == nil)
    let volume = MealVolume(lowMl: 100, highMl: 150, foodAreaCm2: 42)
    let new = MealPhotoRequest(photo: old.photo, mediaType: .jpeg, volume: volume)
    #expect(try dec.decode(Legacy.self, from: enc.encode(new)).photo == old.photo)
    #expect(try dec.decode(MealPhotoRequest.self, from: enc.encode(new)).volume == volume)
    let revision = MealRevisionRequest(
        previous: MealEstimate(items: [], kcalLow: 0, kcalHigh: 0), question: "Oil?", answer: "Yes", volume: volume)
    #expect(try dec.decode(MealRevisionRequest.self, from: enc.encode(revision)).volume == volume)
    struct LegacyRevision: Codable {
        var previous: MealEstimate
        var question: String
        var answer: String
    }
    let legacyRevision = try dec.decode(LegacyRevision.self, from: enc.encode(revision))
    #expect(legacyRevision.answer == revision.answer)
    #expect(try dec.decode(MealRevisionRequest.self, from: enc.encode(legacyRevision)).volume == nil)
}

/// Targets from the scan brief. Tuning seeds are 0..<3, held-out seeds start at 20_000 (10_000 was used up while tuning).
/// By default only 12 held-out scenes run, to keep the suite fast. FOOD_SCAN_FULL=1 adds the tuning scenes and 8 more.
@Test func foodScanSeedReport() {
    let full = ProcessInfo.processInfo.environment["FOOD_SCAN_FULL"] != nil
    for heldOut in full ? [false, true] : [true] {
        var errors: [Double] = []
        var covered = 0
        var accepted = 0
        var total = 0
        for scene in FoodScanScene.allCases {
            for seed in 0..<(heldOut && full ? 5 : 3) {
                total += 1
                let sample = FoodScanSceneRender(scene, seed: UInt64(seed + (heldOut ? 20_000 : 0)), heldOut: heldOut)
                let outcome = FoodDepthFusion.evaluate(sample.frames(), radius: sample.radius)
                let label = "food scan \(heldOut ? "held-out" : "tuning") \(scene.rawValue) seed=\(seed)"
                switch outcome {
                case .failure(let rejection):
                    print("\(label): rejected at \(rejection.rawValue), truth=\(sample.truthMl)")
                case .success(let result):
                    accepted += 1
                    let mid = (result.lowMl + result.highMl) / 2
                    errors.append(abs(mid - sample.truthMl) / sample.truthMl)
                    if result.lowMl <= sample.truthMl && result.highMl >= sample.truthMl { covered += 1 }
                    print("\(label): truth=\(sample.truthMl), result=\(result.lowMl)...\(result.highMl), error=\(errors.last!)")
                }
            }
        }
        func percentile(_ q: Double) -> Double {
            let sorted = errors.sorted()
            return sorted.isEmpty ? .nan : sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * q + 0.5))]
        }
        let median = percentile(0.5)
        let p90 = percentile(0.9)
        let coverage = accepted == 0 ? 0 : Double(covered) / Double(accepted)
        let acceptance = Double(accepted) / Double(total)
        print(
            "food scan \(heldOut ? "held-out" : "tuning") summary: median error=\(median), p90=\(p90), coverage=\(coverage), acceptance=\(acceptance)"
        )
        if heldOut {
            #expect(median <= 0.15)
            #expect(p90 <= 0.25)
            #expect(coverage >= 0.85)
            #expect(acceptance >= 0.80)
        }
    }
}
