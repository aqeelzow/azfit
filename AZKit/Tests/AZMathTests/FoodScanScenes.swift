import Foundation
import Testing
import simd

@testable import AZMath

/// Independent triangle rasterizer. The estimator receives camera pixels and noisy poses only.
enum FoodScanScene: String, CaseIterable {
    case mound, slab, pair, pieces
}

struct ScanRandom {
    var state: UInt64

    mutating func unit() -> Float {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(state >> 40) / 16_777_216
    }

    mutating func sample(_ low: Float, _ high: Float) -> Float { low + unit() * (high - low) }
}

private struct ScanTriangle {
    var a: SIMD3<Float>
    var b: SIMD3<Float>
    var c: SIMD3<Float>
    var material: Int
}

struct FoodScanSceneRender {
    let radius: Float
    private(set) var truthMl: Double = 0
    private let seed: UInt64
    private let base: Float
    private var triangles: [ScanTriangle] = []
    private let azimuth: Float
    private let elevation: Float
    private let arc: Float
    private let distance: Float
    private let drift: SIMD3<Float>
    private let rotationDrift: Float
    private let planeError: Float

    init(_ scene: FoodScanScene, seed: UInt64, heldOut: Bool, bowl: Bool = false) {
        self.seed = seed
        var rng = ScanRandom(state: seed)
        radius = rng.sample(0.105, 0.143)
        base = rng.sample(0.003, 0.007)
        azimuth = rng.sample(-3, 3)
        elevation = rng.sample(32, 48) * .pi / 180
        arc = rng.sample(61, 84) * .pi / 180
        distance = rng.sample(0.39, 0.51)
        drift = simd_normalize(SIMD3(rng.sample(-1, 1), rng.sample(-1, 1), rng.sample(-1, 1))) * 0.002
        rotationDrift = (rng.unit() > 0.5 ? 1 : -1) * 0.2 * .pi / 180
        planeError = rng.unit() > 0.5 ? 0.003 : -0.003
        let phase = rng.sample(0, 6)
        func ring(_ fraction: Float, _ height: Float) -> [SIMD3<Float>] {
            (0..<96).map { i in
                let t = Float(i) * 2 * .pi / 96
                return SIMD3(cos(t) * fraction * radius, height, sin(t) * fraction * radius)
            }
        }
        func connect(_ near: [SIMD3<Float>], _ far: [SIMD3<Float>], _ material: Int) {
            for i in near.indices {
                let j = (i + 1) % near.count
                triangles.append(ScanTriangle(a: near[i], b: far[i], c: far[j], material: material))
                triangles.append(ScanTriangle(a: near[i], b: far[j], c: near[j], material: material))
            }
        }
        print("SCENE seed=\(seed) r=\(radius) base=\(base) az=\(azimuth) el=\(elevation*57.3) arc=\(arc*57.3) dist=\(distance) drift=\(drift) rot=\(rotationDrift*57.3) plane=\(planeError)")
        let lip = bowl ? rng.sample(0.042, 0.066) : rng.sample(0.009, 0.017)
        let well = bowl ? Float(0.43) : rng.sample(0.75, 0.86)
        connect(ring(0, base), ring(well, base), 1)
        connect(ring(well, base), ring(0.98, lip), 1)
        connect(ring(0.98, lip), ring(1, lip - 0.002), 1)
        connect(ring(1, lip - 0.002), ring(bowl ? 0.45 : 0.92, 0), 1)

        let count: Int
        switch scene {
        case .mound, .slab: count = 1
        case .pair: count = 2
        case .pieces: count = Int(rng.sample(6, 12))
        }
        let layout = rng.sample(-3, 3)
        for item in 0..<count {
            let isSlab = scene == .slab || (scene == .pair && item == 1)
            let angle = rng.sample(-3, 3)
            let direction = Float(item) * 2 * .pi / Float(count) + layout
            let spread = count == 1 ? rng.sample(0, 0.016) : radius * (scene == .pieces ? rng.sample(0.48, 0.61) : 0.37)
            let cx = cos(direction) * spread
            let cz = sin(direction) * spread
            let rx: Float
            let rz: Float
            let h: Float
            if scene == .pieces {
                rx = rng.sample(0.008, 0.016)
                rz = rng.sample(0.008, 0.015)
                h = rng.sample(0.009, 0.028)
            } else {
                rx = radius * (count == 2 ? rng.sample(0.22, 0.30) : rng.sample(0.37, 0.53))
                rz = rx * rng.sample(0.62, 1.08)
                h = isSlab ? rng.sample(0.014, 0.028) : rng.sample(0.028, 0.060)
            }
            let lobe = rng.sample(0.03, heldOut ? 0.16 : 0.11)
            let skew = rng.sample(-0.16, 0.16)
            let order: Float = heldOut ? 5 : 3
            let power = isSlab ? rng.sample(3.2, 6) : rng.sample(0.7, 1.45)
            func foodRing(_ u: Float) -> [SIMD3<Float>] {
                let y = h * (1 - pow(u, power * 2))
                return (0..<40).map { i in
                    let t = Float(i) * 2 * .pi / 40
                    let r = u * (1 + lobe * sin(order * t + phase) + 0.035 * cos(2 * t))
                    let x = rx * (cos(t) * r + skew * y / h)
                    let z = rz * sin(t) * r
                    return SIMD3(cx + x * cos(angle) - z * sin(angle), base + y, cz + x * sin(angle) + z * cos(angle))
                }
            }
            let first = triangles.count
            var inner = foodRing(0)
            for band in 1...14 {
                let outer = foodRing(Float(band) / 14)
                connect(inner, outer, item + 2)
                inner = outer
            }
            for face in triangles[first...] {
                let ab = face.b - face.a
                let ac = face.c - face.a
                let twiceArea = abs(ab.x * ac.z - ab.z * ac.x)
                truthMl += Double(twiceArea * (face.a.y + face.b.y + face.c.y - 3 * base)) * 1e6 / 6
            }
        }
    }

    /// Ten views along the arc with the depth a monocular model would give. Poses carry the drift and plane error
    /// ARKit would, the depth is taken from the true scene.
    func frames(width: Int = 320, count: Int = 10, lidar: Bool = false) -> [FoodScanFrame] {
        (0..<count).map { render(view: $0, of: count, width: width, lidar: lidar) }
    }

    private func render(view: Int, of count: Int, width: Int, lidar: Bool) -> FoodScanFrame {
        var rng = ScanRandom(state: seed &+ UInt64(view) &* 7993)
        let u = Float(view) / Float(count - 1) - 0.5
        let yaw = azimuth + arc * u
        let pitch = elevation + u * 0.06
        let back = SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
        let right = simd_normalize(simd_cross(SIMD3(0, 1, 0), back))
        let up = simd_cross(back, right)
        let origin = back * distance + SIMD3(0, 0.014, 0)
        var pose = simd_float4x4(columns: (SIMD4(right, 0), SIMD4(up, 0), SIMD4(back, 0), SIMD4(origin, 1)))
        let height = width * 3 / 4
        let f = Float(width) * 0.84
        let mx = Float(width) / 2
        let my = Float(height) / 2
        func project(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let delta = p - origin
            let iz = -1 / simd_dot(delta, back)
            return SIMD3(mx + simd_dot(right, delta) * f * iz, my - simd_dot(up, delta) * f * iz, iz)
        }
        var inverse = [Float](repeating: 0, count: width * height)
        for face in triangles {
            let a = project(face.a)
            let b = project(face.b)
            let c = project(face.c)
            let xmin = max(0, Int(floor(min(a.x, b.x, c.x))))
            let xmax = min(width - 1, Int(ceil(max(a.x, b.x, c.x))))
            let ymin = max(0, Int(floor(min(a.y, b.y, c.y))))
            let ymax = min(height - 1, Int(ceil(max(a.y, b.y, c.y))))
            let det = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
            guard abs(det) > 1e-5, xmin <= xmax, ymin <= ymax else { continue }
            for row in ymin...ymax {
                for col in xmin...xmax {
                    let x = Float(col) - c.x
                    let y = Float(row) - c.y
                    let wa = ((b.y - c.y) * x + (c.x - b.x) * y) / det
                    let wb = ((c.y - a.y) * x + (a.x - c.x) * y) / det
                    let wc = 1 - wa - wb
                    guard min(wa, wb, wc) >= 0 else { continue }
                    let iz = wa * a.z + wb * b.z + wc * c.z
                    if iz > inverse[row * width + col] { inverse[row * width + col] = iz }
                }
            }
        }
        // The table is the plane y = 0 wherever no triangle is hit.
        for row in 0..<height {
            for col in 0..<width where inverse[row * width + col] == 0 {
                let ray = right * ((Float(col) - mx) / f) + up * ((my - Float(row)) / f) - back
                inverse[row * width + col] = ray.y < 0 ? -ray.y / origin.y : 0
            }
        }
        let error = drift * (2 * u) + SIMD3(rng.sample(-0.0006, 0.0006), rng.sample(-0.0006, 0.0006), rng.sample(-0.0006, 0.0006))
        pose = pose * simd_float4x4(simd_quatf(angle: rotationDrift * 2 * u, axis: simd_normalize(SIMD3(0.3, 0.8, 0.5))))
        pose.columns.3 += SIMD4(error + SIMD3(0, planeError, 0), 0)
        let intrinsics = SIMD4(f, f, mx, my)
        if lidar {
            let depth = inverse.map { $0 > 0 ? 1 / $0 + rng.sample(-0.002, 0.002) : 0 }
            return FoodScanFrame(
                cameraFromPlate: pose.inverse, intrinsics: intrinsics, width: width, height: height, gray: [], depth: depth)
        }
        let disparity = simulatedDepthModel(inverseDepth: inverse, width: width, height: height, rng: &rng)
        return FoodScanFrame(
            cameraFromPlate: pose.inverse, intrinsics: intrinsics, width: width, height: height, gray: [], depth: [],
            disparity: disparity)
    }
}

/// What a monocular depth model gives, as far as the fusion is concerned: disparity up to a per-frame affine change
/// of inverse depth, with a slow warp, edge blur, noise, and sometimes a patch of nonsense where the food is glossy.
func simulatedDepthModel(inverseDepth w: [Float], width: Int, height: Int, rng: inout ScanRandom) -> [Float] {
    let slope = rng.sample(0.15, 0.6)
    let zero = rng.sample(0.3, 1.0)
    var p = w.map { ($0 - zero) * slope }
    let low = p.min() ?? 0
    let span = max(1e-3, (p.max() ?? 1) - low)
    let env = ProcessInfo.processInfo.environment
    let phases = (0..<8).map { _ in rng.sample(0, 6.28) }
    for y in 0..<height {
        for x in 0..<width {
            let fx = Float(x) / Float(width)
            let fy = Float(y) / Float(height)
            let scale = (env["NOWARP"] != nil ? 0 : 0.02) * sin(6.28 * (1.3 * fx + 0.4 * fy) + phases[0]) * cos(6.28 * 0.8 * fy + phases[1])
            let shift = (env["NOWARP"] != nil ? 0 : 0.012) * span * sin(6.28 * (0.7 * fx - 0.9 * fy) + phases[2]) * cos(6.28 * 1.1 * fx + phases[3])
            p[y * width + x] = p[y * width + x] * (1 + scale) + shift
        }
    }
    var blurred = p
    for y in 1..<(height - 1) {
        for x in 1..<(width - 1) {
            var sum: Float = 0
            for dy in -1...1 { for dx in -1...1 { sum += p[(y + dy) * width + x + dx] } }
            blurred[y * width + x] = sum / 9
        }
    }
    p = blurred
    for i in p.indices { p[i] += (rng.unit() + rng.unit() - 1) * (env["NONOISE"] != nil ? 0 : 0.006) * span }
    if rng.unit() < 0.6 && env["NOGARB"] == nil {
        for _ in 0..<(1 + Int(rng.unit() * 2)) {
            let cx = rng.sample(0.25, 0.75) * Float(width)
            let cy = rng.sample(0.25, 0.75) * Float(height)
            let radius = rng.sample(0.06, 0.12) * Float(width)
            let value = low + rng.unit() * span
            for y in 0..<height {
                for x in 0..<width where hypot(Float(x) - cx, Float(y) - cy) < radius {
                    p[y * width + x] = value + (rng.unit() - 0.5) * 0.05 * span
                }
            }
        }
    }
    return p
}
