import AZModel
import Foundation
import simd

/// Signed change of bearing around the plate, independent of distance walked.
public enum FoodOrbit {
    public static func angle(from start: SIMD2<Float>, to end: SIMD2<Float>) -> Float {
        atan2(start.x * end.y - start.y * end.x, simd_dot(start, end)) * 180 / .pi
    }
}

/// Food volume from per-frame depth (D-048).
///
/// Every frame carries either metric depth (LiDAR) or relative depth from a monocular model. A model's output is
/// affine in inverse depth, so each frame is first aligned to metric with pixels whose depth the pose already
/// knows: the table around the plate, then the bare plate floor (a second pass that also absorbs slow warps).
/// Pixels are then back-projected to plate coordinates and fused into one height map with a weighted median over
/// frames, and the volume is the height above the plate floor summed over the food cells. The range comes from
/// resampling frames.
public enum FoodDepthFusion {
    public enum Rejection: String, Error, Sendable {
        case frameContract, coverage, alignment, floor, unseen, volume, cancelled
    }

    /// Cells across the plate's bounding square. 64 is about 4 mm on a dinner plate, about two pixels of a 320 wide frame.
    static let grid = 64
    /// Share of the plate radius that holds the bare floor estimate and the food.
    private static let floorRadius: Float = 0.7
    private static let foodRadius: Float = 0.95
    private static let modelUncertainty = 0.18
    private static let depthUncertainty = 0.06

    public static func measure(_ frames: [FoodScanFrame], radius: Float) -> MealVolume? {
        if case .success(let volume) = evaluate(frames, radius: radius) { return volume }
        return nil
    }

    /// What `evaluate` saw on the way, for tuning from a saved scan. Filled as far as the run got.
    public struct Diagnostics: Sendable {
        public var frameCount = 0
        public var metric = false
        /// Largest horizontal distance between two camera positions, in metres.
        public var reach: Float = 0
        /// Frames aligned to the table (all of them with LiDAR).
        public var aligned = 0
        /// Frames left after the floor refit (the ones that were fused).
        public var refit = 0
        public var floorHeight: Float?
        public var unseen: Double?
        public var ml: Double?
        public var sigma: Double?
        public var half: Double?
        public var rejection: Rejection?
        public init() {}
    }

    public static func evaluate(_ frames: [FoodScanFrame], radius: Float) -> Result<MealVolume, Rejection> {
        var diagnostics = Diagnostics()
        return evaluate(frames, radius: radius, diagnostics: &diagnostics)
    }

    public static func evaluate(
        _ frames: [FoodScanFrame], radius: Float, diagnostics: inout Diagnostics
    ) -> Result<MealVolume, Rejection> {
        let result = run(frames, radius: radius, diagnostics: &diagnostics)
        if case .failure(let rejection) = result { diagnostics.rejection = rejection }
        return result
    }

    private static func run(_ frames: [FoodScanFrame], radius: Float, diagnostics: inout Diagnostics) -> Result<MealVolume, Rejection> {
        diagnostics.frameCount = frames.count
        guard let first = frames.first, (0.065...0.19).contains(radius) else { return .failure(.frameContract) }
        let metric = !first.depth.isEmpty
        diagnostics.metric = metric
        let pixels = first.width * first.height
        guard (metric ? 3 : 6)...16 ~= frames.count,
            frames.allSatisfy({
                $0.width == first.width && $0.height == first.height && (8...640).contains($0.width) && (8...640).contains($0.height)
                    && $0.depth.isEmpty != metric && ($0.depth.count == pixels || $0.disparity.count == pixels)
                    && $0.intrinsics.x > 1 && $0.intrinsics.y > 1
            })
        else { return .failure(.frameContract) }
        let views = frames.map(View.init)
        var reach: Float = 0
        for a in views {
            for b in views { reach = max(reach, hypot(a.origin.x - b.origin.x, a.origin.z - b.origin.z)) }
        }
        diagnostics.reach = reach
        guard reach >= (metric ? 0.065 : 0.15), views.allSatisfy({ $0.origin.y > 0.1 }) else { return .failure(.coverage) }

        var plane: [Mapping?] = Array(repeating: nil, count: views.count)
        if !metric {
            for i in views.indices {
                guard !Task.isCancelled else { return .failure(.cancelled) }
                plane[i] = alignToTable(views[i], frames[i], radius: radius)
            }
        }
        let usable = views.indices.filter { metric || plane[$0] != nil }
        diagnostics.aligned = usable.count
        guard usable.count >= (metric ? 3 : 6) else { return .failure(.alignment) }

        var maps = [CellMap]()
        for i in usable {
            guard !Task.isCancelled else { return .failure(.cancelled) }
            maps.append(CellMap(views[i], frames[i], plane[i], radius: radius))
        }
        let minimum = metric ? 2 : 3
        var fused = fuse(maps, Array(maps.indices), minimum: minimum)
        guard var floor = Floor(fused, radius: radius) else { return .failure(.floor) }
        diagnostics.floorHeight = floor.base
        diagnostics.refit = maps.count

        if !metric {
            // Second pass: refit each frame with the bare floor around the food as extra known depth.
            let mask = foodMask(fused, floor: floor, radius: radius)
            maps.removeAll()
            for i in usable {
                guard !Task.isCancelled else { return .failure(.cancelled) }
                // A frame the floor can't confirm is dropped: the table alone leaves its warp uncorrected.
                guard let refit = alignToFloor(views[i], frames[i], start: plane[i]!, base: floor.base, mask: mask, radius: radius)
                else { continue }
                maps.append(CellMap(views[i], frames[i], refit, radius: radius))
            }
            diagnostics.refit = maps.count
            guard maps.count >= 6 else { return .failure(.alignment) }
            fused = fuse(maps, Array(maps.indices), minimum: minimum)
            guard let again = Floor(fused, radius: radius) else { return .failure(.floor) }
            floor = again
            diagnostics.floorHeight = again.base
        }
        // Drop what disagrees with the consensus by more than a centimetre (a glossy patch the model got wrong), so
        // one bad frame cannot sway the frames left out in the range below.
        for i in maps.indices {
            for c in 0..<grid * grid where maps[i].weight[c] > 0 && !fused[c].isNaN && abs(maps[i].height[c] - fused[c]) > 0.012 {
                maps[i].weight[c] = 0
            }
        }
        fused = fuse(maps, Array(maps.indices), minimum: minimum)
        guard let whole = floor.volume(fused, radius: radius) else { return .failure(.volume) }
        diagnostics.ml = whole.ml
        diagnostics.unseen = whole.unseen
        guard whole.unseen <= 0.2 else { return .failure(.unseen) }

        var rng = Lcg(state: 0x5EED)
        var resampled: [Double] = []
        for _ in 0..<16 {
            guard !Task.isCancelled else { return .failure(.cancelled) }
            // Leave three frames out: duplicating a bad frame, as a bootstrap does, overstates the spread.
            var left = Array(maps.indices)
            for _ in 0..<min(3, maps.count - minimum) { left.remove(at: Int(rng.next() * Float(left.count)) % left.count) }
            let picks = left
            let sample = fuse(maps, picks, minimum: minimum)
            if let f = Floor(sample, radius: radius), let v = f.volume(sample, radius: radius) { resampled.append(v.ml) }
        }
        let mean = resampled.reduce(0, +) / Double(max(resampled.count, 1))
        // Delete-d jackknife: the spread of subsets scales up by (n - d) / d.
        let removed = Double(min(3, maps.count - minimum))
        let scale = (Double(maps.count) - removed) / max(removed, 1)
        let sigma =
            resampled.count > 3
            ? sqrt(scale * resampled.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(resampled.count - 1)) : whole.ml
        let trust = metric ? depthUncertainty : modelUncertainty
        let half = (pow(2 * sigma, 2) + pow(trust * whole.ml, 2)).squareRoot() + whole.unseen * whole.ml
        diagnostics.sigma = sigma
        diagnostics.half = half
        guard whole.ml >= 15, half <= 0.8 * whole.ml else { return .failure(.volume) }
        return .success(MealVolume(lowMl: whole.ml - half, highMl: whole.ml + half, foodAreaCm2: whole.areaCm2))
    }

    // MARK: Geometry

    struct View {
        let origin: SIMD3<Float>
        let right: SIMD3<Float>
        let up: SIMD3<Float>
        let back: SIMD3<Float>
        let k: SIMD4<Float>
        let width: Int
        let height: Int

        init(_ frame: FoodScanFrame) {
            let m = frame.cameraFromPlate.inverse
            origin = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            right = SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
            up = SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
            back = SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
            k = frame.intrinsics
            width = frame.width
            height = frame.height
        }

        /// Plate-frame ray through a pixel, scaled so that its length along the optical axis is one.
        func ray(_ x: Float, _ y: Float) -> SIMD3<Float> {
            right * ((x - k.z) / k.x) + up * ((k.w - y) / k.y) - back
        }

        /// Where a ray meets the horizontal plane at `height`, as (x, z, optical depth).
        func hit(_ x: Float, _ y: Float, plane height: Float) -> SIMD3<Float>? {
            let d = ray(x, y)
            guard d.y < -0.08 else { return nil }
            let t = (height - origin.y) / d.y
            guard t > 0.1, t < 2 else { return nil }
            return SIMD3(origin.x + t * d.x, origin.z + t * d.z, t)
        }
    }

    // MARK: Per-frame alignment

    /// inverse depth = (c0 + c1 u + c2 v) p + (c3 + c4 u + c5 v), with p the frame's standardized disparity.
    struct Mapping: Sendable {
        var c: [Double] = [1, 0, 0, 0, 0, 0]
        var mean: Float = 0
        var scale: Float = 1

        func inverseDepth(_ raw: Float, _ u: Float, _ v: Float) -> Float {
            let p = Double((raw - mean) / scale)
            let du = Double(u)
            let dv = Double(v)
            return Float((c[0] + c[1] * du + c[2] * dv) * p + c[3] + c[4] * du + c[5] * dv)
        }
    }

    struct Anchor {
        var p: Float
        var u: Float
        var v: Float
        var w: Float
    }

    private static func standardize(_ frame: FoodScanFrame) -> (mean: Float, scale: Float) {
        var sum: Double = 0
        var square: Double = 0
        var n: Double = 0
        for i in stride(from: 0, to: frame.disparity.count, by: 7) where frame.disparity[i].isFinite {
            sum += Double(frame.disparity[i])
            square += Double(frame.disparity[i]) * Double(frame.disparity[i])
            n += 1
        }
        guard n > 10 else { return (0, 1) }
        let mean = sum / n
        return (Float(mean), Float(max(1e-6, (square / n - mean * mean).squareRoot())))
    }

    private static func collect(
        _ view: View, _ frame: FoodScanFrame, standard: (mean: Float, scale: Float), plane: Float, radii: ClosedRange<Float>,
        radius: Float, stride step: Int, skip: (SIMD3<Float>) -> Bool = { _ in false }
    ) -> [Anchor] {
        var out: [Anchor] = []
        for y in Swift.stride(from: 0, to: view.height, by: step) {
            for x in Swift.stride(from: 0, to: view.width, by: step) {
                let raw = frame.disparity[y * view.width + x]
                guard raw.isFinite, let hit = view.hit(Float(x), Float(y), plane: plane) else { continue }
                let r = hypot(hit.x, hit.y) / radius
                guard radii.contains(r), !skip(hit) else { continue }
                out.append(
                    Anchor(
                        p: (raw - standard.mean) / standard.scale, u: (Float(x) / Float(view.width) - 0.5) * 2,
                        v: (Float(y) / Float(view.height) - 0.5) * 2, w: 1 / hit.z))
            }
        }
        return out
    }

    private static func alignToTable(_ view: View, _ frame: FoodScanFrame, radius: Float) -> Mapping? {
        let standard = standardize(frame)
        let anchors = collect(view, frame, standard: standard, plane: 0, radii: 1.15...2.6, radius: radius, stride: 3)
        guard anchors.count >= 250, var (mapping, _) = fit(anchors, warp: false, start: nil, ridge: 0) else { return nil }
        mapping.mean = standard.mean
        mapping.scale = standard.scale
        return mapping
    }

    private static func alignToFloor(
        _ view: View, _ frame: FoodScanFrame, start: Mapping, base: Float, mask: [Bool], radius: Float
    ) -> Mapping? {
        let standard = (mean: start.mean, scale: start.scale)
        var anchors = collect(view, frame, standard: standard, plane: 0, radii: 1.15...2.6, radius: radius, stride: 3)
        let n = grid
        let floorAnchors = collect(
            view, frame, standard: standard, plane: base, radii: 0...0.72, radius: radius, stride: 1,
            skip: { hit in
                let c = Int((hit.x / radius + 1) * 0.5 * Float(n))
                let r = Int((hit.y / radius + 1) * 0.5 * Float(n))
                return c < 0 || r < 0 || c >= n || r >= n || mask[r * n + c]
            })
        guard floorAnchors.count >= 60 else { return nil }
        anchors += floorAnchors
        guard let (fitted, quality) = fit(anchors, warp: true, start: start, ridge: 0.03), quality < 0.05 else { return nil }
        var mapping = fitted
        mapping.mean = start.mean
        mapping.scale = start.scale
        return mapping
    }

    /// Robust fit of inverse depth on disparity. Returns the mapping and the typical relative residual.
    static func fit(_ anchors: [Anchor], warp: Bool, start: Mapping?, ridge: Double) -> (Mapping, Double)? {
        var mapping = start ?? Mapping()
        if start == nil {
            guard let seed = ransac(anchors) else { return nil }
            mapping.c = [seed.0, 0, 0, seed.1, 0, 0]
        }
        let used = warp ? [0, 1, 2, 3, 4, 5] : [0, 3]
        var sigma = 0.0
        for _ in 0..<10 {
            var residuals = [Double](repeating: 0, count: anchors.count)
            for (i, a) in anchors.enumerated() {
                residuals[i] = Double(a.w - mapping.inverseDepth(a.p * mapping.scale + mapping.mean, a.u, a.v))
            }
            let median = residuals.map { abs($0) }.sorted()[anchors.count / 2]
            sigma = max(1.4826 * median, 0.002)
            var normal = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 6)
            var rhs = [Double](repeating: 0, count: 6)
            for (i, a) in anchors.enumerated() {
                let z = residuals[i] / (4.685 * sigma)
                guard abs(z) < 1 else { continue }
                let weight = (1 - z * z) * (1 - z * z)
                let phi = [Double(a.p), Double(a.p * a.u), Double(a.p * a.v), 1, Double(a.u), Double(a.v)]
                // Solve for the change in coefficients: residual = phi . delta.
                for r in used {
                    for c in used { normal[r][c] += weight * phi[r] * phi[c] }
                    rhs[r] += weight * phi[r] * residuals[i]
                }
            }
            for r in used where r != 0 && r != 3 {
                normal[r][r] += ridge * Double(anchors.count)
                rhs[r] -= ridge * Double(anchors.count) * mapping.c[r]
            }
            guard let delta = solve(normal, rhs, used: used) else { return nil }
            for (j, r) in used.enumerated() { mapping.c[r] += delta[j] }
        }
        let ws = anchors.map(\.w).sorted()
        guard mapping.c[0] > 0, ws[ws.count / 2] > 0 else { return nil }
        let final = anchors.map { abs(Double($0.w - mapping.inverseDepth($0.p * mapping.scale + mapping.mean, $0.u, $0.v))) }.sorted()
        let quality = final[final.count / 2] * 1.4826 / Double(ws[ws.count / 2])
        let inliers = final.filter { $0 < 3 * sigma }.count
        guard inliers * 2 >= anchors.count else { return nil }
        return (mapping, quality)
    }

    /// A line through two anchors, kept when most others agree. Food and clutter never get a majority.
    private static func ransac(_ anchors: [Anchor]) -> (Double, Double)? {
        var rng = Lcg(state: 7)
        let sample = Swift.stride(from: 0, to: anchors.count, by: max(1, anchors.count / 500)).map { anchors[$0] }
        let ws = sample.map(\.w).sorted()
        let tolerance = Double(0.03 * ws[ws.count / 2])
        var best: (Int, Double, Double)?
        for _ in 0..<120 {
            let a = sample[Int(rng.next() * Float(sample.count)) % sample.count]
            let b = sample[Int(rng.next() * Float(sample.count)) % sample.count]
            guard abs(a.p - b.p) > 0.2 else { continue }
            let slope = Double(a.w - b.w) / Double(a.p - b.p)
            guard slope > 0 else { continue }
            let offset = Double(a.w) - slope * Double(a.p)
            let count = sample.filter { abs(Double($0.w) - slope * Double($0.p) - offset) < tolerance }.count
            if count > (best?.0 ?? 0) { best = (count, slope, offset) }
        }
        guard let best, best.0 * 2 >= sample.count else { return nil }
        return (best.1, best.2)
    }

    private static func solve(_ matrix: [[Double]], _ rhs: [Double], used: [Int]) -> [Double]? {
        let n = used.count
        var a = (0..<n).map { r in (0..<n).map { c in matrix[used[r]][used[c]] } + [rhs[used[r]]] }
        for col in 0..<n {
            guard let pivot = (col..<n).max(by: { abs(a[$0][col]) < abs(a[$1][col]) }), abs(a[pivot][col]) > 1e-12 else { return nil }
            a.swapAt(col, pivot)
            for r in 0..<n where r != col {
                let f = a[r][col] / a[col][col]
                for c in col...n { a[r][c] -= f * a[col][c] }
            }
        }
        return (0..<n).map { a[$0][n] / a[$0][$0] }
    }

    // MARK: Height maps

    /// One frame's surface height per cell: a weighted mean of the pixels that land in it.
    struct CellMap {
        var height: [Float]
        var weight: [Float]

        init(_ view: View, _ frame: FoodScanFrame, _ mapping: Mapping?, radius: Float) {
            let n = FoodDepthFusion.grid
            var sum = [Float](repeating: 0, count: n * n)
            var total = [Float](repeating: 0, count: n * n)
            let inverse = Float(n) / (2 * radius)
            let w = view.width
            for y in 0..<view.height {
                let row = view.up * ((view.k.w - Float(y)) / view.k.y) - view.back
                let v = (Float(y) / Float(view.height) - 0.5) * 2
                for x in 0..<w {
                    let i = y * w + x
                    var depth: Float
                    if let mapping {
                        let raw = frame.disparity[i]
                        guard raw.isFinite else { continue }
                        let inv = mapping.inverseDepth(raw, (Float(x) / Float(w) - 0.5) * 2, v)
                        guard inv > 0.25 else { continue }
                        depth = 1 / inv
                    } else {
                        depth = frame.depth[i]
                        guard depth.isFinite, depth > 0.1, depth < 3 else { continue }
                    }
                    let ray = view.right * ((Float(x) - view.k.z) / view.k.x) + row
                    let point = view.origin + depth * ray
                    let c = Int((point.x + radius) * inverse)
                    let r = Int((point.z + radius) * inverse)
                    guard point.x > -radius, point.z > -radius, c < n, r < n, point.y > -0.04, point.y < 0.16 else { continue }
                    // Looking straight down gives the most reliable height.
                    let weight = max(0.1, -ray.y / simd_length(ray))
                    sum[r * n + c] += weight * point.y
                    total[r * n + c] += weight
                }
            }
            var h = zip(sum, total).map { $1 > 0 ? $0 / $1 : 0 }
            var wt = total.map { $0 >= 0.3 ? min($0, 6) : 0 }
            // Oblique views leave single empty cells between pixels: fill them from their neighbours.
            let measured = wt
            for row in 1..<(n - 1) {
                for col in 1..<(n - 1) where measured[row * n + col] == 0 {
                    var near: [Float] = []
                    for j in [row * n + col - 1, row * n + col + 1, (row - 1) * n + col, (row + 1) * n + col] where measured[j] > 0 {
                        near.append(h[j])
                    }
                    guard near.count >= 3 else { continue }
                    near.sort()
                    h[row * n + col] = near[near.count / 2]
                    wt[row * n + col] = 0.3
                }
            }
            height = h
            weight = wt
        }
    }

    /// Robust consensus across frames per cell. NaN where fewer than `minimum` frames saw the cell.
    static func fuse(_ maps: [CellMap], _ picks: [Int], minimum: Int, window: Float = 0.008) -> [Float] {
        let n = grid
        var out = [Float](repeating: .nan, count: n * n)
        var items: [(Float, Float)] = []
        items.reserveCapacity(picks.count)
        for cell in 0..<n * n {
            items.removeAll(keepingCapacity: true)
            for i in picks where maps[i].weight[cell] > 0 { items.append((maps[i].height[cell], maps[i].weight[cell])) }
            guard items.count >= minimum else { continue }
            // The densest cluster of heights wins and its mean is the cell. A frame the model got wrong lands
            // anywhere, so it never forms a cluster, while the frames that agree do.
            var best: Float = 0
            var centre: Float = 0
            for item in items {
                var support: Float = 0
                for other in items where abs(other.0 - item.0) <= window { support += other.1 }
                if support > best {
                    best = support
                    centre = item.0
                }
            }
            var sum: Float = 0
            var total: Float = 0
            for item in items where abs(item.0 - centre) <= window {
                sum += item.0 * item.1
                total += item.1
            }
            out[cell] = sum / total
        }
        return out
    }

    // MARK: Plate floor and volume

    struct Floor {
        let base: Float
        /// Floor height per radial band from `floorRadius` outward, where the rim may rise.
        let bands: [Float]

        private static let bandWidth: Float = 0.04

        init?(_ fused: [Float], radius: Float) {
            let n = FoodDepthFusion.grid
            let step = 2 * radius / Float(n)
            var inner: [Float] = []
            var rings = [[Float]](repeating: [], count: 8)
            for row in 0..<n {
                for col in 0..<n where !fused[row * n + col].isNaN {
                    let r = hypot((Float(col) + 0.5) * step - radius, (Float(row) + 0.5) * step - radius) / radius
                    if r < FoodDepthFusion.floorRadius {
                        inner.append(fused[row * n + col])
                    } else if r < 0.97 {
                        rings[Int((r - FoodDepthFusion.floorRadius) / Floor.bandWidth)].append(fused[row * n + col])
                    }
                }
            }
            guard inner.count >= 150 else { return nil }
            inner.sort()
            let floor = Floor.mode(of: inner, from: inner[inner.count / 4])
            // The bare floor is flat: its lowest third sits within a centimetre.
            guard (-0.012...0.03).contains(floor), inner[inner.count * 3 / 10] - inner[inner.count / 10] <= 0.01 else { return nil }
            base = floor
            bands = rings.map { values in
                guard values.count >= 12 else { return floor }
                let sorted = values.sorted()
                return max(floor, Floor.mode(of: sorted, from: sorted[sorted.count / 4]))
            }
        }

        /// The peak of the lowest cluster of heights: mean shift from a low percentile, which is not biased low by
        /// noise the way the percentile itself is.
        static func mode(of values: [Float], from start: Float) -> Float {
            var centre = start
            for _ in 0..<8 {
                var sum: Float = 0
                var count: Float = 0
                for v in values where abs(v - centre) <= 0.006 {
                    sum += v
                    count += 1
                }
                guard count > 0 else { break }
                centre = sum / count
            }
            return centre
        }

        func level(atRadius r: Float) -> Float {
            r < FoodDepthFusion.floorRadius ? base : bands[min(7, Int((r - FoodDepthFusion.floorRadius) / Floor.bandWidth))]
        }

        func volume(_ seen: [Float], radius: Float) -> (ml: Double, areaCm2: Double, unseen: Double)? {
            let n = FoodDepthFusion.grid
            // Cells too few frames saw take the average of the cells around them, twice over.
            var fused = seen
            for _ in 0..<2 {
                let before = fused
                for row in 1..<(n - 1) {
                    for col in 1..<(n - 1) where before[row * n + col].isNaN {
                        var sum: Float = 0
                        var count: Float = 0
                        for dy in -1...1 {
                            for dx in -1...1 where !before[(row + dy) * n + col + dx].isNaN {
                                sum += before[(row + dy) * n + col + dx]
                                count += 1
                            }
                        }
                        if count >= 3 { fused[row * n + col] = sum / count }
                    }
                }
            }
            let step = 2 * radius / Float(n)
            var above = [Float](repeating: 0, count: n * n)
            var cells = 0
            var unseen = 0
            for row in 0..<n {
                for col in 0..<n {
                    let r = hypot((Float(col) + 0.5) * step - radius, (Float(row) + 0.5) * step - radius) / radius
                    guard r < FoodDepthFusion.foodRadius else { continue }
                    cells += 1
                    let h = fused[row * n + col]
                    if seen[row * n + col].isNaN { unseen += 1 }
                    if h.isNaN {
                    } else {
                        above[row * n + col] = h - level(atRadius: r)
                    }
                }
            }
            // Food is where the surface clears the floor by 5 mm and its neighbours do too (a lone speck is noise).
            // Its thin edge, under 5 mm, belongs to it, so the mask grows by one cell.
            var core = [Bool](repeating: false, count: n * n)
            for row in 1..<(n - 1) {
                for col in 1..<(n - 1) where above[row * n + col] > 0.005 {
                    var neighbours = 0
                    for dy in -1...1 {
                        for dx in -1...1 where (dx != 0 || dy != 0) && above[(row + dy) * n + col + dx] > 0.005 { neighbours += 1 }
                    }
                    core[row * n + col] = neighbours >= 3
                }
            }
            var volume: Double = 0
            var count = 0
            for row in 1..<(n - 1) {
                for col in 1..<(n - 1) {
                    var inside = false
                    for dy in -1...1 {
                        for dx in -1...1 where core[(row + dy) * n + col + dx] { inside = true }
                    }
                    guard inside, above[row * n + col] > 0 else { continue }
                    volume += Double(above[row * n + col])
                    count += 1
                }
            }
            guard cells > 0 else { return nil }
            let cell = Double(step * step)
            return (volume * cell * 1e6, Double(count) * cell * 1e4, Double(unseen) / Double(cells))
        }
    }

    /// Cells that hold food or blur from it, grown by two cells.
    private static func foodMask(_ fused: [Float], floor: Floor, radius: Float) -> [Bool] {
        let n = grid
        let step = 2 * radius / Float(n)
        var food = [Bool](repeating: false, count: n * n)
        for row in 0..<n {
            for col in 0..<n where !fused[row * n + col].isNaN {
                let r = hypot((Float(col) + 0.5) * step - radius, (Float(row) + 0.5) * step - radius) / radius
                food[row * n + col] = fused[row * n + col] > floor.level(atRadius: r) + 0.004
            }
        }
        var mask = food
        let dil = 2
        for row in 0..<n {
            for col in 0..<n where food[row * n + col] {
                for dy in -dil...dil {
                    for dx in -dil...dil where row + dy >= 0 && row + dy < n && col + dx >= 0 && col + dx < n {
                        mask[(row + dy) * n + col + dx] = true
                    }
                }
            }
        }
        return mask
    }

    private struct Lcg {
        var state: UInt64

        mutating func next() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(state >> 40) / 16_777_216
        }
    }
}
