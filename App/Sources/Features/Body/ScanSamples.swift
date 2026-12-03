#if DEBUG && targetEnvironment(simulator)
import AZMath
import AZModel
import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// Drawn mannequins for trying scans in the simulator, which has no camera. Never in a release build, or on a phone.
/// No picture of a real person is used.
nonisolated enum ScanSamples {
    /// Saves two made-up scans, eight weeks apart, through the real cutting out and storing. Returns the later one.
    @MainActor
    static func load() async -> UUID? {
        let calendar = Calendar.current
        let now = Date.now
        var last: UUID?
        for (shape, daysAgo, hour, ev) in [(Turn.Shape.earlier, 56, 19, 4.0), (.later, 0, 7, 6.2)] {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            let date = calendar.date(bySettingHour: hour, minute: 12, second: 0, of: day) ?? day
            let scan = await Task.detached { () -> BodyScan? in
                let drawn = Turn(shape: shape).pictures(every: 10)
                let shots = drawn.enumerated().map { ScanRecorder.Shot(picture: $1.jpeg, angle: Double($0) * 10) }
                return try? ScanProcessor.process(
                    shots, takenAt: date, conditions: .init(camera: .front, lightEV: ev), mask: { _, index in drawn[index].mask },
                    progress: { _ in })
            }.value
            guard let scan, (try? ScanStore.shared.add(scan)) != nil else { return last }
            last = scan.id
        }
        return last
    }

    /// A mannequin standing still for a moment, then turning once to its right.
    struct Turn: Sendable {
        enum Shape: Sendable { case earlier, later }
        var shape: Shape
        static let size = CGSize(width: 540, height: 960)

        func degrees(at time: Double) -> Double { min(max(0, time - 7.5) * 14, 360) }

        // MARK: Pose

        /// What a pose detector would say, with the phone finding the person a little off centre at first.
        func reading(at time: Double) -> ScanReading {
            let a = degrees(at: time) * .pi / 180
            let arms = time < 3 ? 0.25 : 1.0
            func joint(_ side: Double, _ up: Double, _ forward: Double = 0, sure: Double = 0.9) -> ScanPose.Point {
                let place = Self.project(side, up, forward, a)
                return .init(x: place.x / Self.size.height, y: place.y / Self.size.height, confidence: sure)
            }
            let face = cos(a) > -0.2 ? 0.9 : 0.1
            let joints: [ScanPose.Joint: ScanPose.Point] = [
                .nose: joint(0, 1.62, 0.1, sure: face), .neck: joint(0, 1.48),
                .leftEar: joint(0.07, 1.62, sure: sin(a) > -0.5 ? 0.8 : 0.1), .rightEar: joint(-0.07, 1.62, sure: sin(a) < 0.5 ? 0.8 : 0.1),
                .leftShoulder: joint(0.17, 1.42), .rightShoulder: joint(-0.17, 1.42), .leftWrist: joint(0.17 + 0.23 * arms, 0.92),
                .rightWrist: joint(-0.17 - 0.23 * arms, 0.92), .leftHip: joint(0.1, 0.94), .rightHip: joint(-0.1, 0.94),
                .leftKnee: joint(0.12, 0.5), .rightKnee: joint(-0.12, 0.5), .leftAnkle: joint(0.14, 0.08), .rightAnkle: joint(-0.14, 0.08),
            ]
            let seen = time > 1.5
            return ScanReading(
                time: time, aspect: Self.size.width / Self.size.height, people: seen ? 1 : 0, pose: seen ? ScanPose(joints: joints) : nil,
                light: .init(person: 0.5, background: 0.4, ev: 6))
        }

        /// Metres on the body to the picture: sideways (the mannequin's left), up, and towards its front.
        private static func project(_ side: Double, _ up: Double, _ forward: Double, _ a: Double) -> (x: Double, y: Double, depth: Double) {
            let across = side * cos(a) - forward * sin(a)
            let towards = side * sin(a) + forward * cos(a)
            let scale = 385 * 2.1 / (2.1 - towards)
            return (270 + across * scale, 480 + (0.9 - up) * scale, towards)
        }

        // MARK: Drawing

        private struct Ball {
            var side: Double
            var up: Double
            var forward: Double
            var radius: Double
            var depthRatio = 1.0
            var color: (Double, Double, Double)
        }

        private var balls: [Ball] {
            let skin = (0.72, 0.56, 0.48)
            let shorts = (0.28, 0.24, 0.5)
            let wide = shape == .earlier ? 1.0 : 0.0
            var result: [Ball] = []
            func limb(
                _ from: (Double, Double, Double), _ to: (Double, Double, Double), _ r0: Double, _ r1: Double,
                _ color: (Double, Double, Double)
            ) {
                for step in 0...40 {
                    let t = Double(step) / 40
                    result.append(
                        Ball(
                            side: from.0 + (to.0 - from.0) * t, up: from.1 + (to.1 - from.1) * t, forward: from.2 + (to.2 - from.2) * t,
                            radius: r0 + (r1 - r0) * t, color: color))
                }
            }
            for s in [-1.0, 1] {
                limb((s * 0.1, 0.9, 0), (s * 0.12, 0.5, 0.01), 0.088 + wide * 0.01, 0.055, skin)
                limb((s * 0.1, 0.92, 0), (s * 0.11, 0.66, 0), 0.096 + wide * 0.01, 0.084 + wide * 0.008, shorts)
                limb((s * 0.12, 0.5, 0.01), (s * 0.135, 0.3, -0.02), 0.055, 0.057, skin)
                limb((s * 0.135, 0.3, -0.02), (s * 0.14, 0.08, 0), 0.055, 0.035, skin)
                limb((s * 0.14, 0.04, 0), (s * 0.15, 0.035, 0.15), 0.038, 0.03, skin)
                limb((s * 0.18, 1.42, 0), (s * 0.3, 1.16, 0), 0.06 - wide * 0.006, 0.043, skin)
                limb((s * 0.3, 1.16, 0), (s * 0.4, 0.92, 0.03), 0.042, 0.028, skin)
                limb((s * 0.4, 0.92, 0.03), (s * 0.43, 0.82, 0.04), 0.034, 0.02, skin)
            }
            // The trunk, as stacked ovals: half width and half depth by height.
            let trunk: [(Double, Double, Double)] = [
                (0.9, 0.16 + wide * 0.015, 0.115 + wide * 0.015), (1.0, 0.155 + wide * 0.025, 0.11 + wide * 0.035),
                (1.1, 0.14 + wide * 0.035, 0.1 + wide * 0.05), (1.22, 0.16 + wide * 0.015, 0.112 + wide * 0.02), (1.34, 0.18, 0.12),
                (1.42, 0.155, 0.1), (1.48, 0.075, 0.07),
            ]
            for (low, high) in zip(trunk, trunk.dropFirst()) {
                for step in 0..<14 {
                    let t = Double(step) / 14
                    let (up, w, d) = (low.0 + (high.0 - low.0) * t, low.1 + (high.1 - low.1) * t, low.2 + (high.2 - low.2) * t)
                    for k in -6...6 {
                        let side = Double(k) / 6 * (w - d * 0.55)
                        result.append(Ball(side: side, up: up, forward: 0, radius: d * 0.97, color: up < 0.99 ? shorts : skin))
                    }
                }
            }
            limb((0, 1.46, 0), (0, 1.56, 0.01), 0.055, 0.05, skin)
            limb((0, 1.6, 0.01), (0, 1.68, 0), 0.08, 0.085, skin)
            limb((0, 1.66, -0.02), (0, 1.71, -0.01), 0.088, 0.082, (0.2, 0.15, 0.14))
            limb((0, 1.63, 0.09), (0, 1.6, 0.1), 0.012, 0.016, skin)
            // Enough of a face and chest for Vision to tell front from back.
            let (white, dark, lips) = ((0.95, 0.95, 0.95), (0.12, 0.09, 0.09), (0.6, 0.3, 0.3))
            for s in [-1.0, 1] {
                limb((s * 0.024, 1.638, 0.068), (s * 0.038, 1.638, 0.064), 0.0115, 0.0115, white)
                limb((s * 0.031, 1.638, 0.076), (s * 0.031, 1.638, 0.076), 0.0065, 0.0065, dark)
                limb((s * 0.02, 1.662, 0.078), (s * 0.044, 1.662, 0.068), 0.006, 0.005, dark)
                limb((s * 0.084, 1.64, 0), (s * 0.084, 1.6, 0.005), 0.016, 0.012, skin)
                limb((s * 0.085, 1.31, 0.112), (s * 0.085, 1.31, 0.112), 0.011, 0.011, lips)
            }
            limb((-0.024, 1.565, 0.07), (0.024, 1.565, 0.07), 0.01, 0.01, lips)
            limb((0, 1.06, 0.098), (0, 1.05, 0.098), 0.006, 0.006, dark)
            return result
        }

        struct Picture: Sendable {
            var jpeg: Data
            var mask: Silhouette
        }

        /// The whole turn, drawn on every core.
        func pictures(every step: Double) -> [Picture] {
            let count = Int(360 / step)
            let results = Mutex([Picture?](repeating: nil, count: count))
            DispatchQueue.concurrentPerform(iterations: count) { i in
                let picture = draw(Double(i) * step)
                results.withLock { $0[i] = picture }
            }
            return results.withLock { $0.compactMap { $0 } }
        }

        /// Every ball into a depth map, then lit by the slope between neighbouring points, so the body reads as one
        /// smooth surface in a plain room.
        private func draw(_ degrees: Double) -> Picture? {
            let a = degrees * .pi / 180
            let (width, height) = (Int(Self.size.width), Int(Self.size.height))
            var depth = [Float](repeating: -1000, count: width * height)
            var owner = [Int32](repeating: -1, count: width * height)
            let balls = balls
            for (number, ball) in balls.enumerated() {
                let place = Self.project(ball.side, ball.up, ball.forward, a)
                let scale = 385 * 2.1 / (2.1 - place.depth)
                let r = Float(ball.radius * scale)
                let (cx, cy, base) = (Float(place.x), Float(place.y), Float(place.depth * 385))
                for y in max(0, Int(cy - r))...min(height - 1, Int(cy + r)) {
                    for x in max(0, Int(cx - r))...min(width - 1, Int(cx + r)) {
                        let (dx, dy) = (Float(x) - cx, Float(y) - cy)
                        let left = r * r - dx * dx - dy * dy
                        guard left > 0 else { continue }
                        let z = base + left.squareRoot()
                        if z > depth[y * width + x] {
                            depth[y * width + x] = z
                            owner[y * width + x] = Int32(number)
                        }
                    }
                }
            }
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            var mask = [UInt8](repeating: 0, count: width * height)
            for y in 0..<height {
                for x in 0..<width {
                    let i = y * width + x
                    var color = y > 790 ? (0.42, 0.4, 0.4) : (0.6, 0.64, 0.66)
                    if owner[i] >= 0 {
                        mask[i] = 255
                        // The slope over a few points, ignoring the edge of the body.
                        func slope(_ back: Int, _ ahead: Int) -> Double {
                            guard owner[back] >= 0, owner[ahead] >= 0 else { return 0 }
                            return Double(min(max((depth[ahead] - depth[back]) / 8, -2.5), 2.5))
                        }
                        let across = slope(y * width + max(x - 4, 0), y * width + min(x + 4, width - 1))
                        let down = slope(max(y - 4, 0) * width + x, min(y + 4, height - 1) * width + x)
                        let length = (across * across + down * down + 1).squareRoot()
                        let light = max(0, (across * 0.35 + down * 0.45 + 0.82) / length)
                        let base = balls[Int(owner[i])].color
                        color = (base.0 * (0.4 + 0.8 * light), base.1 * (0.4 + 0.8 * light), base.2 * (0.4 + 0.8 * light))
                    }
                    pixels[i * 4] = UInt8(min(color.0, 1) * 255)
                    pixels[i * 4 + 1] = UInt8(min(color.1, 1) * 255)
                    pixels[i * 4 + 2] = UInt8(min(color.2, 1) * 255)
                }
            }
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(pixels) as CFData),
                let image = CGImage(
                    width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                    shouldInterpolate: true, intent: .defaultIntent)
            else { return nil }
            let data = NSMutableData()
            guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
            guard CGImageDestinationFinalize(target) else { return nil }
            return Picture(jpeg: data as Data, mask: Silhouette(width: width, height: height, pixels: mask))
        }
    }
}
#endif
