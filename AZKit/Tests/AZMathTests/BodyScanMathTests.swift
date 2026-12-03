import AZModel
import Foundation
import Testing

@testable import AZMath

/// A made-up person 2 m away, turned `degrees` to their right, as a pose detector would report them.
private func pose(
    turned degrees: Double, arms: Double = 25, noise: Double = 0, swapBehind: Bool = false, x: Double = 0.28, scale: Double = 1,
    using generator: inout SeededGenerator
) -> ScanPose {
    let a = degrees * .pi / 180
    func joint(_ side: Double, _ forward: Double, _ y: Double, _ confidence: Double = 0.9) -> ScanPose.Point {
        // Turning to their right, the person's front swings to the picture's left and their left side comes forward.
        let across = side * cos(a) - forward * sin(a)
        func jitter() -> Double { noise == 0 ? 0 : Double.random(in: -noise...noise, using: &generator) }
        return .init(x: x + across * scale + jitter(), y: 0.5 + (y - 0.5) * scale + jitter(), confidence: confidence)
    }
    let swing = sin(arms * .pi / 180) * 0.2
    let drop = cos(arms * .pi / 180) * 0.2
    let faceSeen = cos(a) > -0.2 ? 0.9 : 0.1
    var joints: [ScanPose.Joint: ScanPose.Point] = [
        .nose: joint(0, 0.045, 0.21, faceSeen), .neck: joint(0, 0, 0.27),
        .leftEar: joint(0.03, 0, 0.21, sin(a) > -0.5 ? 0.8 : 0.1), .rightEar: joint(-0.03, 0, 0.21, sin(a) < 0.5 ? 0.8 : 0.1),
        .leftShoulder: joint(0.07, 0, 0.28), .rightShoulder: joint(-0.07, 0, 0.28),
        .leftWrist: joint(0.07 + swing, 0, 0.28 + drop), .rightWrist: joint(-0.07 - swing, 0, 0.28 + drop),
        .leftHip: joint(0.04, 0, 0.48), .rightHip: joint(-0.04, 0, 0.48),
        .leftKnee: joint(0.045, 0, 0.64), .rightKnee: joint(-0.045, 0, 0.64),
        .leftAnkle: joint(0.05, 0, 0.8), .rightAnkle: joint(-0.05, 0, 0.8),
    ]
    if swapBehind, cos(a) < 0 {
        (joints[.leftShoulder], joints[.rightShoulder]) = (joints[.rightShoulder], joints[.leftShoulder])
    }
    return ScanPose(joints: joints)
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (state ^ (state >> 29)) &* 0xBF58_476D_1CE4_E5B9
    }
}

@Suite struct ScanTurnTests {
    /// Runs a turn at `rate` degrees a second, 8 readings a second, and returns the tracker and each reading's error.
    private func run(
        rate: Double, noise: Double = 0, swapBehind: Bool = false, seed: UInt64 = 1, until end: Double = 362
    ) -> (tracker: TurnTracker, errors: [Double], bins: Set<Int>) {
        var generator = SeededGenerator(state: seed)
        var tracker = TurnTracker(frontRatio: 0.7)
        var errors: [Double] = []
        var bins: Set<Int> = []
        var time = 0.0
        while time < end / abs(rate) + 1.5, !tracker.isDone {
            let truth = min(abs(rate) * time, min(end, 360)) * (rate < 0 ? -1 : 1)
            tracker.update(pose(turned: truth, noise: noise, swapBehind: swapBehind, using: &generator), at: time)
            errors.append(abs(min(tracker.progress, 360) - abs(truth)))
            if let bin = ScanFrames.bin(tracker.progress) { bins.insert(bin) }
            time += 0.125
        }
        return (tracker, errors, bins)
    }

    @Test(arguments: [12.0, 18, 30, -12, -18, -30]) func followsAWholeTurnEitherWay(rate: Double) {
        let (tracker, errors, bins) = run(rate: rate)
        #expect(tracker.isDone)
        #expect(tracker.direction == (rate > 0 ? 1 : -1))
        #expect(errors.max()! < 27)
        #expect(bins.count >= 28)
    }

    @Test(arguments: 1...12) func followsANoisyTurn(seed: Int) {
        let (tracker, errors, _) = run(rate: seed.isMultiple(of: 2) ? 15 : -15, noise: 0.006, seed: UInt64(seed))
        #expect(tracker.isDone)
        #expect(errors.reduce(0, +) / Double(errors.count) < 12)
    }

    @Test func followsWhenShouldersAreSwappedFromBehind() {
        let (tracker, errors, _) = run(rate: 15, swapBehind: true)
        #expect(tracker.isDone)
        #expect(errors.reduce(0, +) / Double(errors.count) < 15)
    }

    @Test(arguments: [0.0, 60, 120, 200, 280]) func stoppingEarlyIsNotDone(end: Double) {
        let (tracker, _, _) = run(rate: 15, noise: 0.004, until: end)
        #expect(!tracker.isDone)
        #expect(abs(tracker.progress - end) < 30)
    }

    @Test func turningBackDoesNotFinishTheTurn() {
        var generator = SeededGenerator(state: 3)
        var tracker = TurnTracker(frontRatio: 0.7)
        for i in 0..<240 {
            let time = Double(i) * 0.125
            let truth = time < 8 ? time * 15 : max(0, 120 - (time - 8) * 15)
            tracker.update(pose(turned: truth, using: &generator), at: time)
        }
        #expect(!tracker.isDone)
    }

    @Test func sidesAndOrder() {
        #expect([0.0, 44, 46, 180, 270, 320, 359].map(TurnTracker.side) == [.front, .front, .left, .back, .right, .front, .front])
        let left = run(rate: -20, until: 100).tracker
        #expect(left.order == [.front, .right, .back, .left])
        #expect(left.side == .right)
        #expect(left.fill(.right) > 0.2)
        #expect(left.fill(.left) == 0)
    }
}

@Suite struct ScanFramesTests {
    @Test func completeNeedsEnoughFramesAndNoBigGap() {
        let full = stride(from: 0.0, to: 360, by: 10).map { $0 }
        #expect(ScanFrames.isComplete(full))
        #expect(ScanFrames.isComplete(full.filter { !(100...120).contains($0) }))
        #expect(!ScanFrames.isComplete(full.filter { !(100...140).contains($0) }))
        #expect(!ScanFrames.isComplete(full.filter { $0 < 310 }))
        #expect(!ScanFrames.isComplete([]))
    }

    @Test func keyFramesAreTheNearestGoingRound() {
        let keys = ScanFrames.keyFrames([12, 85, 98, 176, 262, 355])
        #expect(keys == [.front: 5, .left: 1, .back: 3, .right: 4])
        #expect(ScanFrames.nearest(to: 5, in: []) == nil)
    }
}

@Suite struct ScanFramingTests {
    private func reading(
        _ pose: ScanPose?, people: Int = 1, aspect: Double = 0.5625, body: ScanBox? = nil, light: ScanLight? = nil
    ) -> ScanReading {
        ScanReading(time: 0, aspect: aspect, people: people, pose: pose, body: body, light: light)
    }

    private func standing(_ degrees: Double = 0, arms: Double = 25, x: Double = 0.28, scale: Double = 1) -> ScanPose {
        var generator = SeededGenerator(state: 1)
        return pose(turned: degrees, arms: arms, x: x, scale: scale, using: &generator)
    }

    @Test func readyPersonHasNoIssue() {
        #expect(ScanFraming.issue(reading(standing())) == nil)
    }

    @Test func findsEachProblem() {
        #expect(ScanFraming.issue(reading(standing(), aspect: 1.78)) == .phoneSideways)
        #expect(ScanFraming.issue(reading(nil, people: 0)) == .nobody)
        #expect(ScanFraming.issue(reading(standing(), people: 2)) == .severalPeople)
        #expect(ScanFraming.issue(reading(standing(scale: 1.35))) == .tooClose)
        #expect(ScanFraming.issue(reading(standing(scale: 0.5))) == .tooFar)
        // At the picture's right, facing the camera, is the person's left: they step right.
        #expect(ScanFraming.issue(reading(standing(x: 0.4, scale: 0.8))) == .moveRight)
        #expect(ScanFraming.issue(reading(standing(x: 0.16, scale: 0.8))) == .moveLeft)
        #expect(ScanFraming.issue(reading(standing(arms: 3))) == .armsOut)
        #expect(ScanFraming.issue(reading(standing(arms: 75, scale: 0.8))) == .armsIn)
        #expect(ScanFraming.issue(reading(standing(180))) == .faceCamera)
        #expect(ScanFraming.issue(reading(standing(90))) == .faceCamera)
        #expect(ScanFraming.issue(reading(standing(), body: .init(minX: 0.1, minY: 0.2, maxX: 0.4, maxY: 1))) == .cutOff)
    }

    @Test func checksTheLight() {
        #expect(ScanFraming.issue(reading(standing(), light: .init(person: 0.1, background: 0.1, ev: 5))) == .tooDark)
        #expect(ScanFraming.issue(reading(standing(), light: .init(person: 0.4, background: 0.4, ev: 1))) == .tooDark)
        #expect(ScanFraming.issue(reading(standing(), light: .init(person: 0.2, background: 0.8, ev: 9))) == .backlit)
        #expect(ScanFraming.issue(reading(standing(), light: .init(person: 0.2, background: 0.3, ev: nil))) == nil)
    }

    @Test func midTurnOnlyTheBodyInTheFrameMatters() {
        #expect(ScanFraming.issue(reading(standing(180, arms: 3)), turning: true) == nil)
        #expect(ScanFraming.issue(reading(standing(90), people: 2), turning: true) == .severalPeople)
    }

    @Test func countdownWaitsCountsAndGoes() {
        var countdown = ScanCountdown()
        #expect(countdown.update(.nobody, at: 0) == .waiting(.nobody))
        #expect(countdown.update(nil, at: 1) == .waiting(nil))
        #expect(countdown.update(nil, at: 2.1) == .counting(3))
        #expect(countdown.update(nil, at: 3.1) == .counting(2))
        #expect(countdown.update(nil, at: 4.1) == .counting(1))
        #expect(countdown.update(nil, at: 5.1) == .go)
    }

    @Test func oneBadFrameDoesNotStopTheCountButSteppingAwayDoes() {
        var countdown = ScanCountdown()
        _ = countdown.update(nil, at: 1)
        _ = countdown.update(nil, at: 2.1)
        #expect(countdown.update(.armsOut, at: 2.3) == .counting(3))
        #expect(countdown.update(.armsOut, at: 2.9) == .waiting(.armsOut))
        #expect(countdown.update(nil, at: 3) == .waiting(nil))
    }
}

@Suite struct ScanRecorderTests {
    private enum Step { case keepGoing, stop, someoneElse, leave }

    /// Stands ready for 6 seconds, then turns at 15 degrees a second, doing `step` from `at` degrees on.
    private func run(
        _ step: Step = .keepGoing, at: Double = 150, rate: Double = 15
    ) -> (last: ScanRecorder.State, seen: [ScanRecorder.State]) {
        var generator = SeededGenerator(state: 5)
        var recorder = ScanRecorder()
        var seen: [ScanRecorder.State] = []
        for i in 0..<800 {
            let time = Double(i) * 0.125
            var turned = min(max(0, time - 6) * rate, 360)
            let misbehaving = step != .keepGoing && turned >= at
            if step == .stop { turned = min(turned, at) }
            var reading = ScanReading(time: time, aspect: 0.5625, people: 1, pose: pose(turned: turned, using: &generator))
            if misbehaving, step == .someoneElse { reading.people = 2 }
            if misbehaving, step == .leave {
                reading.people = 0
                reading.pose = nil
            }
            let state = recorder.update(reading) { Data([UInt8(i % 256)]) }
            if seen.last != state { seen.append(state) }
            switch state {
            case .done, .failed: return (state, seen)
            default: break
            }
        }
        return (seen[seen.count - 1], seen)
    }

    @Test func countsDownThenKeepsTheWholeTurn() throws {
        let (last, seen) = run()
        #expect(seen.contains(.framing(.counting(3))) && seen.contains(.framing(.counting(1))))
        guard case .done(let shots) = last else {
            Issue.record("ended as \(last)")
            return
        }
        #expect(shots.count >= 28)
        #expect(Set(ScanFrames.keyFrames(shots.map(\.angle)).values).count == 4)
    }

    @Test func stoppingLeavingAndCompanyFail() {
        #expect(run(.stop).last == .failed(.stopped))
        #expect(run(.leave).last == .failed(.lostPerson))
        #expect(run(.someoneElse).last == .failed(.lostPerson))
    }

    @Test func spinningRoundIsNotAScan() {
        let (last, _) = run(rate: 110)
        if case .done = last { Issue.record("a blur was kept") }
    }
}

@Suite struct SilhouetteTests {
    /// A mask from rows of "#" (person), "+" (soft edge) and "." (background).
    private func mask(_ rows: [String]) -> Silhouette {
        Silhouette(
            width: rows[0].count, height: rows.count,
            pixels: rows.joined().map { $0 == "#" ? 255 : $0 == "+" ? 20 : 0 })
    }

    @Test func boundsAndCenter() throws {
        let bounds = try #require(mask(["......", "..##..", "..##..", "......"]).bounds())
        #expect(bounds == .init(minX: 2, minY: 1, maxX: 3, maxY: 2, centerX: 2.5))
        #expect(mask(["...", "..."]).bounds() == nil)
    }

    @Test func keepsOnlyTheBiggestPieceAndItsSoftEdge() {
        let kept = mask(["+##..#", ".##..#", ".##..+"]).keepingLargestRegion()
        #expect(kept == mask(["+##...", ".##...", ".##..."]))
        #expect(mask(["..", ".."]).keepingLargestRegion() == mask(["..", ".."]))
    }

    @Test func everyFrameEndsUpTheSameHeightCentredOnTheFloor() {
        // Someone drifting towards the phone and to the side as they turn.
        let bodies = (0..<36).map { i in
            let drift = sin(Double(i) / 36 * .pi) * 0.06
            return ScanNormalizer.Body(top: 0.15 - drift, bottom: 0.85 + drift, centerX: 0.28 + drift)
        }
        let canvas = ScanNormalizer.Canvas.standard
        for (body, place) in zip(bodies, ScanNormalizer.placements(bodies)) {
            #expect(abs(body.height * place.scale - canvas.bodyHeight) < 25)
            #expect(abs(body.centerX * place.scale + place.x - canvas.width / 2) < 20)
            #expect(abs(body.bottom * place.scale + place.y - canvas.floor) < 20)
        }
    }

    @Test func oneRaggedCutOutDoesNotJumpAndABadOneIsDropped() {
        var bodies = [ScanNormalizer.Body](repeating: .init(top: 0.1, bottom: 0.8, centerX: 0.28), count: 12)
        bodies[5].top = 0.14
        #expect(Set(ScanNormalizer.placements(bodies).map(\.scale)).count == 1)
        #expect(ScanNormalizer.outliers(bodies).isEmpty)
        bodies[7].top = 0.4
        #expect(ScanNormalizer.outliers(bodies) == [7])
    }
}

@Suite struct ScanDifferenceTests {
    private func scan(hour: Int, ev: Double?, camera: BodyScan.Conditions.Camera = .front) -> BodyScan {
        BodyScan(
            takenAt: Date(timeIntervalSince1970: Double(hour) * 3600), conditions: .init(camera: camera, lightEV: ev), frames: [],
            keyFrames: [:])
    }

    @Test func flagsWhatChanged() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        #expect(ScanDifference.between(scan(hour: 7, ev: 6), scan(hour: 8, ev: 6.5), calendar: calendar).isEmpty)
        // Either side of midnight is close.
        #expect(ScanDifference.between(scan(hour: 23, ev: nil), scan(hour: 24, ev: 6), calendar: calendar).isEmpty)
        #expect(
            ScanDifference.between(scan(hour: 7, ev: 4), scan(hour: 19, ev: 8, camera: .back), calendar: calendar) == [
                .timeOfDay, .light, .camera,
            ])
    }
}
