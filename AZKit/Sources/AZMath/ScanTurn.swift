import AZModel
import Foundation

/// Follows one slow turn from the pose in each frame. Shoulder width alone can't tell coming from going, so this keeps
/// a probability for every angle in either direction, moves them all forward the way people turn, and weighs each by
/// how well it explains the shoulders, the face and the ears.
public struct TurnTracker: Sendable, Equatable {
    /// Frames are kept every 10 degrees.
    public static let binCount = 36
    /// Degrees a second. Faster than this blurs and leaves gaps.
    public static let tooFast = 45.0

    /// Degrees turned so far, whichever way the person is going.
    public private(set) var progress = 0.0
    /// 1 turning to their right (the camera sees the left side first), -1 to their left. 0 until it's clear.
    public private(set) var direction = 0
    /// Degrees a second, smoothed.
    public private(set) var speed = 0.0
    public private(set) var isDone = false
    /// When the turn last moved forward.
    public private(set) var lastAdvance: Double?

    private static let step = 2.0
    private static let states = Int(360 / step) + 1
    /// How likely each speed is, in degrees a second: standing still, a slow turn, rarely quicker, hardly ever back.
    private static let moves: [(speed: Double, weight: Double)] = [
        (-30, 0.004), (-12, 0.012), (0, 0.3), (8, 0.16), (16, 0.2), (24, 0.15), (36, 0.1), (55, 0.05), (80, 0.02),
    ]

    private let frontRatio: Double
    /// Probabilities for 0...360 turning right, then the same turning left.
    private var chances: [Double]
    private var turned = 0.0
    private var time: Double?
    private var homeReadings = 0

    /// `frontRatio` is the person's shoulder ratio facing the camera, measured just before the turn.
    public init(frontRatio: Double) {
        self.frontRatio = max(frontRatio, 0.3)
        chances = [Double](repeating: 0, count: Self.states * 2)
        chances[0] = 0.5
        chances[Self.states] = 0.5
    }

    /// The angle in the turn, 0..<360, as `ScanSide.angle` counts it.
    public var scanAngle: Double { angle(atProgress: turned) }

    /// `progress` as an angle in the turn. Ask once the turn is over: its first degrees don't show the direction yet.
    public func angle(atProgress progress: Double) -> Double { Self.wrap(direction < 0 ? -progress : progress) }

    /// The sides in the order this turn shows them.
    public var order: [ScanSide] { direction < 0 ? [.front, .right, .back, .left] : [.front, .left, .back, .right] }

    /// The side facing the camera now.
    public var side: ScanSide { Self.side(at: scanAngle) }

    /// How much of a side's quarter of the turn is done, 0 to 1. Front's quarter is both ends of the turn, so it
    /// starts first and finishes last.
    public func fill(_ side: ScanSide) -> Double {
        if isDone { return 1 }
        let place = Double(order.firstIndex(of: side) ?? 0)
        if place == 0 { return (min(progress, 45) + max(0, progress - 315)) / 90 }
        return min(max((progress - (place * 90 - 45)) / 90, 0), 1)
    }

    public mutating func update(_ pose: ScanPose, at now: Double) {
        guard !isDone, pose.torso != nil else { return }
        // Nil when the far shoulder is hidden. The face and ears still say something.
        let shoulders = pose.shoulderRatio.map { min(max($0 / frontRatio, -1.1), 1.1) }
        guard let before = time else {
            time = now
            lastAdvance = now
            return
        }
        guard now > before else { return }
        time = now
        // After a gap the turn can't be assumed to have kept going all the while.
        let elapsed = min(now - before, 0.6)
        move(elapsed)
        weigh(pose, shoulders: shoulders)

        let right = chances[..<Self.states].reduce(0, +)
        if direction == 0, turned > 25, max(right, 1 - right) > 0.9 { direction = right > 0.5 ? 1 : -1 }
        let estimate = bestAngle(offset: right >= 0.5 ? 0 : Self.states)
        speed += ((estimate - turned) / elapsed - speed) * min(elapsed / 0.8, 1)
        turned = estimate
        if turned > progress + 1 { lastAdvance = now }
        progress = max(progress, turned)

        // Shoulder width barely changes in the last degrees, so being square to the camera again ends the turn.
        let home = turned > 325 && (shoulders ?? 0) > 0.9 && pose.face >= ScanPose.minConfidence
        homeReadings = home ? homeReadings + 1 : 0
        if homeReadings >= 3 || turned >= 356 {
            isDone = true
            progress = 360
        }
    }

    /// Spreads the probabilities by how far someone could have turned in `elapsed` seconds.
    private mutating func move(_ elapsed: Double) {
        var next = [Double](repeating: 0, count: chances.count)
        for offset in [0, Self.states] {
            for i in 0..<Self.states where chances[offset + i] > 1e-12 {
                for (speed, weight) in Self.moves {
                    let place = min(max(Double(i) + speed * elapsed / Self.step, 0), Double(Self.states - 1))
                    let low = Int(place)
                    let high = min(low + 1, Self.states - 1)
                    let share = place - Double(low)
                    let chance = chances[offset + i] * weight
                    next[offset + low] += chance * (1 - share)
                    next[offset + high] += chance * share
                }
            }
        }
        chances = next
    }

    /// Multiplies in how well each angle explains the pose. Nothing is ruled out by one reading: detectors swap a
    /// person's shoulders from behind, and see faces that aren't there.
    private mutating func weigh(_ pose: ScanPose, shoulders: Double?) {
        let face = pose.face >= ScanPose.minConfidence
        let nose = pose.noseLead.flatMap { abs($0) > 0.08 ? $0 : nil }
        let ears = (pose.joints[.leftEar]?.confidence ?? 0) - (pose.joints[.rightEar]?.confidence ?? 0)
        func bell(_ miss: Double) -> Double { exp(-miss * miss / (2 * 0.12 * 0.12)) }
        var total = 0.0
        for i in chances.indices where chances[i] > 0 {
            let isRight = i < Self.states
            let degrees = Double(isRight ? i : i - Self.states) * Self.step * (isRight ? 1 : -1)
            let facing = cos(degrees * .pi / 180)
            let side = sin(degrees * .pi / 180)
            var fit = shoulders.map { 0.7 * bell($0 - facing) + 0.3 * bell(-$0 - facing) + 0.002 } ?? bell(facing * 0.3)
            if abs(facing + 0.1) > 0.2 { fit *= face == (facing > 0) ? 0.9 : 0.1 }
            if let nose { fit *= side * nose > 0.1 * abs(nose) ? 0.8 : 0.2 }
            if abs(ears) > 0.3 { fit *= side * ears > 0 ? 0.7 : 0.3 }
            chances[i] *= fit
            total += chances[i]
        }
        guard total > 0 else { return }
        for i in chances.indices { chances[i] /= total }
    }

    /// The middle of the likeliest 30 degrees.
    private func bestAngle(offset: Int) -> Double {
        let half = Int(15 / Self.step)
        let part = Array(chances[offset..<(offset + Self.states)])
        var best = (mass: -1.0, angle: 0.0)
        for center in part.indices {
            var mass = 0.0
            var sum = 0.0
            for i in max(0, center - half)...min(part.count - 1, center + half) {
                mass += part[i]
                sum += part[i] * Double(i) * Self.step
            }
            if mass > best.mass { best = (mass, mass > 0 ? sum / mass : 0) }
        }
        return best.angle
    }

    public static func wrap(_ degrees: Double) -> Double {
        let rest = degrees.truncatingRemainder(dividingBy: 360)
        return rest < 0 ? rest + 360 : rest
    }

    public static func side(at angle: Double) -> ScanSide {
        ScanSide.allCases[Int((wrap(angle) / 90).rounded()) % 4]
    }

    /// The short way round between two angles, 0 to 180.
    public static func gap(_ a: Double, _ b: Double) -> Double {
        let difference = wrap(a - b)
        return min(difference, 360 - difference)
    }
}

/// Which frames of a turn to keep, and which to show.
public enum ScanFrames {
    /// The bin of a degree of progress, or nil past the turn.
    public static func bin(_ progress: Double) -> Int? {
        let bin = Int(progress / (360 / Double(TurnTracker.binCount)))
        return (0..<TurnTracker.binCount).contains(bin) ? bin : nil
    }

    /// A turn worth keeping: enough frames, and no big piece of it missing.
    public static func isComplete(_ angles: [Double]) -> Bool {
        guard angles.count >= 20 else { return false }
        let sorted = angles.map(TurnTracker.wrap).sorted()
        let gaps = zip(sorted, sorted.dropFirst()).map { $1 - $0 } + [360 - sorted[sorted.count - 1] + sorted[0]]
        return (gaps.max() ?? 360) <= 45
    }

    /// The frame nearest an angle, going round.
    public static func nearest(to angle: Double, in angles: [Double]) -> Int? {
        angles.indices.min { TurnTracker.gap(angles[$0], angle) < TurnTracker.gap(angles[$1], angle) }
    }

    public static func keyFrames(_ angles: [Double]) -> [ScanSide: Int] {
        var keys: [ScanSide: Int] = [:]
        for side in ScanSide.allCases { keys[side] = nearest(to: side.angle, in: angles) }
        return keys
    }
}
