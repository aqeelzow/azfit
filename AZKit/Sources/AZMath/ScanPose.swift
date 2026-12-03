import AZModel
import Foundation

/// A person's joints in one camera frame. Coordinates are fractions of the image height, from the top left of an
/// unmirrored picture, so distances are the same across and down. Left and right are the person's own.
public struct ScanPose: Sendable, Equatable {
    public enum Joint: Sendable, Hashable, CaseIterable {
        case nose, leftEar, rightEar, neck
        case leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
        case root, leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle
    }

    public struct Point: Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var confidence: Double

        public init(x: Double, y: Double, confidence: Double = 1) {
            self.x = x
            self.y = y
            self.confidence = confidence
        }
    }

    public static let minConfidence = 0.3
    public var joints: [Joint: Point]

    public init(joints: [Joint: Point]) { self.joints = joints }

    /// The joint, if it was found with any certainty.
    public subscript(joint: Joint) -> Point? {
        joints[joint].flatMap { $0.confidence >= Self.minConfidence ? $0 : nil }
    }

    /// Shoulder middle to hip middle. The one length that barely changes as a person turns. Side on, the far shoulder
    /// and hip are often hidden, and the neck and the root between the hips stand in.
    public var torso: Double? {
        guard let a = middle(.leftShoulder, .rightShoulder) ?? self[.neck] ?? self[.leftShoulder] ?? self[.rightShoulder],
            let b = middle(.leftHip, .rightHip) ?? self[.root] ?? self[.leftHip] ?? self[.rightHip]
        else { return nil }
        let length = hypot(a.x - b.x, a.y - b.y)
        return length > 0.02 ? length : nil
    }

    /// Shoulder width over torso length: positive facing the camera, negative facing away, near 0 side on.
    public var shoulderRatio: Double? {
        guard let torso, let left = self[.leftShoulder], let right = self[.rightShoulder] else { return nil }
        return (left.x - right.x) / torso
    }

    /// How surely the face is seen, 0 to 1.
    public var face: Double { joints[.nose]?.confidence ?? 0 }

    /// Which way the nose points against the ears or neck, over torso length. Positive is the picture's left, which is
    /// where a person turning to their right looks.
    public var noseLead: Double? {
        guard let torso, let nose = self[.nose] else { return nil }
        let ears = [self[.leftEar], self[.rightEar]].compactMap { $0?.x }
        guard let base = ears.isEmpty ? self[.neck]?.x : ears.reduce(0, +) / Double(ears.count) else { return nil }
        return (base - nose.x) / torso
    }

    /// Degrees each arm hangs from straight down. Nil when a shoulder or wrist isn't seen.
    public var armAngles: [Double]? {
        var angles: [Double] = []
        for (shoulder, wrist) in [(Joint.leftShoulder, Joint.leftWrist), (.rightShoulder, .rightWrist)] {
            guard let s = self[shoulder], let w = self[wrist] else { return nil }
            angles.append(atan2(abs(w.x - s.x), w.y - s.y) * 180 / .pi)
        }
        return angles
    }

    private func middle(_ a: Joint, _ b: Joint) -> Point? {
        guard let a = self[a], let b = self[b] else { return nil }
        return Point(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }
}
