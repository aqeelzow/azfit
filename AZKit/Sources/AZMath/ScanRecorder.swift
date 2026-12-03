import AZModel
import Foundation

/// Runs a scan from the camera's readings: waits for the person to be in place, counts down, follows the turn and
/// keeps one picture every 10 degrees, then says whether the whole turn was caught. It holds no camera, so tests and
/// made-up frames drive it the same way.
public struct ScanRecorder: Sendable {
    public struct Shot: Sendable, Equatable {
        public var picture: Data
        /// Degrees in the turn, 0..<360.
        public var angle: Double

        public init(picture: Data, angle: Double) {
            self.picture = picture
            self.angle = angle
        }
    }

    public struct Turning: Sendable, Equatable {
        public var side: ScanSide
        /// How much of each side is done, in `ScanSide.allCases` order.
        public var fills: [Double]
        public var direction: Int
        public var issue: ScanIssue?
        public var isTooFast: Bool
        public var isStalled: Bool
    }

    public enum Failure: Sendable, Equatable { case lostPerson, stopped, missedPart }

    public enum State: Sendable, Equatable {
        case framing(ScanCountdown.State)
        case turning(Turning)
        case done([Shot])
        case failed(Failure)
    }

    /// Seconds without seeing one whole person, and without turning, before giving up.
    public static let lostLimit = 8.0
    public static let stallHint = 4.0
    public static let stallLimit = 25.0

    private var countdown = ScanCountdown()
    private var ratios: [Double] = []
    private var tracker: TurnTracker?
    private var kept: [Int: (picture: Data, progress: Double)] = [:]
    private var lastGood: Double?
    private var finished: State?

    public init() {}

    public var isTurning: Bool { tracker != nil && finished == nil }

    /// `picture` is asked for only when this frame is worth keeping.
    public mutating func update(_ reading: ScanReading, picture: () -> Data?) -> State {
        if let finished { return finished }
        guard tracker != nil else { return frame(reading, picture: picture) }
        return turn(reading, picture: picture)
    }

    private mutating func frame(_ reading: ScanReading, picture: () -> Data?) -> State {
        let issue = ScanFraming.issue(reading)
        let state = countdown.update(issue, at: reading.time)
        switch state {
        case .waiting: ratios = []
        case .counting:
            if issue == nil, let ratio = reading.pose?.shoulderRatio { ratios.append(ratio) }
        case .go:
            let sorted = ratios.sorted()
            tracker = TurnTracker(frontRatio: sorted.isEmpty ? reading.pose?.shoulderRatio ?? 0.7 : sorted[sorted.count / 2])
            lastGood = reading.time
            return turn(reading, picture: picture)
        }
        return .framing(state)
    }

    private mutating func turn(_ reading: ScanReading, picture: () -> Data?) -> State {
        guard var tracker else { return .failed(.stopped) }
        let issue = ScanFraming.issue(reading, turning: true)
        // With someone else in the picture, whose shoulders these are is a guess.
        if reading.people == 1, let pose = reading.pose { tracker.update(pose, at: reading.time) }
        self.tracker = tracker
        if issue == nil {
            lastGood = reading.time
            if let bin = ScanFrames.bin(tracker.progress), kept[bin] == nil, let data = picture() {
                kept[bin] = (data, tracker.progress)
            }
        } else if reading.time - (lastGood ?? reading.time) > Self.lostLimit {
            return finish(.failed(.lostPerson))
        }
        if tracker.isDone {
            let shots = kept.sorted { $0.key < $1.key }
                .map { Shot(picture: $0.value.picture, angle: tracker.angle(atProgress: $0.value.progress)) }
                .sorted { $0.angle < $1.angle }
            return finish(ScanFrames.isComplete(shots.map(\.angle)) ? .done(shots) : .failed(.missedPart))
        }
        let still = reading.time - (tracker.lastAdvance ?? reading.time)
        if still > Self.stallLimit { return finish(.failed(.stopped)) }
        return .turning(
            Turning(
                side: tracker.side, fills: ScanSide.allCases.map(tracker.fill), direction: tracker.direction, issue: issue,
                isTooFast: tracker.speed > TurnTracker.tooFast, isStalled: still > Self.stallHint))
    }

    /// Drops the pictures: the caller has them, or the turn can't be used.
    private mutating func finish(_ state: State) -> State {
        kept = [:]
        finished = if case .done = state { .done([]) } else { state }
        return state
    }
}
