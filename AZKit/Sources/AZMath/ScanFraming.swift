import Foundation

/// What the scan camera saw in one analysed frame.
public struct ScanReading: Sendable, Equatable {
    /// Seconds on the camera's clock.
    public var time: Double
    /// Width over height of the picture.
    public var aspect: Double
    /// People found. `pose` is the largest of them.
    public var people: Int
    public var pose: ScanPose?
    /// The silhouette's box from segmentation, in the pose's coordinates. Nil when it wasn't measured.
    public var body: ScanBox?
    public var light: ScanLight?

    public init(time: Double, aspect: Double, people: Int, pose: ScanPose?, body: ScanBox? = nil, light: ScanLight? = nil) {
        self.time = time
        self.aspect = aspect
        self.people = people
        self.pose = pose
        self.body = body
        self.light = light
    }
}

public struct ScanBox: Sendable, Equatable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
    public var midX: Double { (minX + maxX) / 2 }
}

public struct ScanLight: Sendable, Equatable {
    /// Average brightness of the person and of everything else, 0 to 1.
    public var person: Double
    public var background: Double
    /// Scene brightness from the camera's exposure, at ISO 100. Nil when the camera doesn't say.
    public var ev: Double?

    public init(person: Double, background: Double, ev: Double?) {
        self.person = person
        self.background = background
        self.ev = ev
    }
}

/// The one thing to fix before a scan can start, most basic first.
public enum ScanIssue: Sendable, Equatable {
    case phoneSideways, nobody, severalPeople
    case cutOff, tooClose, tooFar, moveLeft, moveRight
    case tooDark, backlit
    case faceCamera, armsIn, armsOut
}

public enum ScanFraming {
    /// The body's height as a share of the picture's. About 2 m away with a phone at hip height.
    public static let bodyHeight = 0.45...0.9
    /// Space wanted between the body and the picture's edge, as a share of its height.
    public static let margin = 0.02
    public static let armAngle = 10.0...55.0

    /// Nil when everything is ready. `turning` checks only what still matters mid-turn. Left and right are the person's own:
    /// facing the camera, their left is the unmirrored picture's right.
    public static func issue(_ reading: ScanReading, turning: Bool = false) -> ScanIssue? {
        guard reading.aspect < 1 else { return .phoneSideways }
        guard reading.people > 0, let pose = reading.pose else { return .nobody }
        guard reading.people == 1 else { return .severalPeople }
        guard let box = reading.body ?? estimatedBox(pose) else { return .cutOff }
        if box.height > bodyHeight.upperBound { return .tooClose }
        if box.minY < margin || box.maxY > 1 - margin { return .cutOff }
        let offset = box.midX - reading.aspect / 2
        let cutAtSide = box.minX < margin / 2 || box.maxX > reading.aspect - margin / 2
        if cutAtSide || (!turning && abs(offset) > reading.aspect * 0.14) { return offset > 0 ? .moveRight : .moveLeft }
        guard !turning else { return nil }
        guard pose[.leftAnkle] != nil || pose[.rightAnkle] != nil else { return .cutOff }
        if box.height < bodyHeight.lowerBound { return .tooFar }
        if let light = reading.light {
            if light.person < 0.14 || (light.ev ?? 10) < 2 { return .tooDark }
            if light.person < 0.3, light.background - light.person > 0.3 { return .backlit }
        }
        guard (pose.shoulderRatio ?? 0) > 0.4, pose.face >= ScanPose.minConfidence else { return .faceCamera }
        guard let arms = pose.armAngles else { return .armsOut }
        if arms.contains(where: { $0 < armAngle.lowerBound }) { return .armsOut }
        if arms.contains(where: { $0 > armAngle.upperBound }) { return .armsIn }
        return nil
    }

    /// The body's box from its joints alone, reaching past the nose to the hair and past the ankles to the feet.
    public static func estimatedBox(_ pose: ScanPose) -> ScanBox? {
        guard let torso = pose.torso else { return nil }
        let seen = ScanPose.Joint.allCases.compactMap { pose[$0] }
        guard let left = seen.map(\.x).min(), let right = seen.map(\.x).max(), let top = seen.map(\.y).min(), let low = seen.map(\.y).max()
        else { return nil }
        let pad = torso * 0.2
        return ScanBox(minX: left - pad, minY: top - torso * 0.35, maxX: right + pad, maxY: low + pad)
    }
}

/// Starts the turn by itself: ready for a moment, then 3, 2, 1. Stepping out of place stops the count.
public struct ScanCountdown: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case waiting(ScanIssue?)
        case counting(Int)
        case go
    }

    public static let settle = 1.0
    public static let seconds = 3
    /// A single bad frame doesn't stop the count.
    public static let patience = 0.6

    private var readySince: Double?
    private var lastReady: Double?

    public init() {}

    public mutating func update(_ issue: ScanIssue?, at time: Double) -> State {
        if issue == nil {
            if readySince == nil { readySince = time }
            lastReady = time
        } else if readySince == nil || time - (lastReady ?? 0) > Self.patience {
            readySince = nil
            return .waiting(issue)
        }
        let held = time - (readySince ?? time) - Self.settle
        if held < 0 { return .waiting(nil) }
        let left = Self.seconds - Int(held)
        return left > 0 ? .counting(left) : .go
    }
}
