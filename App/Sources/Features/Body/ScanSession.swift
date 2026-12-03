import AVFoundation
import AZMath
import AZModel
import Observation
import UIKit

/// One visit to the scan screen: runs the camera, turns what it sees into words (on screen and out loud), then cuts
/// out and saves the turn.
@MainActor
@Observable
final class ScanSession {
    enum Phase: Equatable {
        case starting
        case blocked(ScanCamera.Problem)
        case framing(ScanCountdown.State)
        case turning(ScanRecorder.Turning)
        case interrupted
        case processing(Double)
        case failed(title: String, message: String, canSaveAgain: Bool)
        case saved(UUID)
    }

    private(set) var phase = Phase.starting
    private(set) var camera = BodyScan.Conditions.Camera.front
    /// Shown instead of the camera when made-up frames are running (simulator only).
    private(set) var samplePicture: UIImage?
    let source = ScanCamera()
    let voice = ScanVoice()

    private var listening: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var lightEV: Double?
    private var shots: [ScanRecorder.Shot] = []
    private var takenAt = Date.now
    private var masker: ScanProcessor.Masker = ScanProcessor.personMask

    // MARK: Running

    func start(_ camera: BodyScan.Conditions.Camera? = nil) async {
        if let camera { self.camera = camera }
        phase = .starting
        shots = []
        UIApplication.shared.isIdleTimerDisabled = true
        if listening == nil {
            listening = Task { [weak self, updates = source.updates] in
                for await update in updates { self?.receive(update) }
            }
        }
        let problem = await source.start(self.camera)
        // The screen may have been closed while the camera permission was on it.
        guard listening != nil else { return source.stop() }
        if let problem {
            phase = .blocked(problem)
        } else if phase == .starting {
            phase = .framing(.waiting(.nobody))
        }
    }

    func switchCamera() async { await start(camera == .front ? .back : .front) }

    /// Back to the instructions. Pictures not saved yet are dropped. The listener stays: cancelling it would end the
    /// camera's stream for good, and `start` needs it again.
    func pause() {
        source.stop()
        work?.cancel()
        work = nil
        shots = []
        samplePicture = nil
        phase = .starting
        voice.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// The screen is closing.
    func end() {
        pause()
        listening?.cancel()
        listening = nil
    }

    private func receive(_ update: ScanCamera.Update) {
        switch phase {
        // Anything still in the stream from before a stop.
        case .starting, .processing, .saved, .failed, .blocked: return
        default: break
        }
        switch update {
        case .state(let state, let ev): receive(state, lightEV: ev)
        case .interrupted:
            phase = .interrupted
            voice.stop()
        case .resumed: phase = .framing(.waiting(.nobody))
        case .failed: fail("The camera stopped", "Try again in a moment.")
        case .tooHot: fail("Your iPhone is too hot", "Let it cool down for a few minutes, then scan again.")
        }
    }

    private func receive(_ state: ScanRecorder.State, lightEV: Double?) {
        if let lightEV { self.lightEV = lightEV }
        switch state {
        case .framing(let countdown):
            if countdown != .go { phase = .framing(countdown) }
        case .turning(let turning): phase = .turning(turning)
        case .done(let shots):
            self.shots = shots
            takenAt = .now
            source.stop()
            voice.say("Done. You can relax.", now: true)
            save()
            return
        case .failed(let failure):
            switch failure {
            case .lostPerson: fail("Lost sight of you", "Only you, head to feet, should be in the picture for the whole turn.")
            case .stopped: fail("The turn stopped", "Keep turning the same way until you face the phone again.")
            case .missedPart: fail("Missed part of the turn", "Turn slower, about half a minute all the way round.")
            }
            return
        }
        guide()
    }

    private func fail(_ title: String, _ message: String, canSaveAgain: Bool = false) {
        source.stop()
        phase = .failed(title: title, message: message, canSaveAgain: canSaveAgain)
        voice.say("\(title). \(message)", now: true)
    }

    // MARK: Saving

    /// Cuts out and saves the turn held in memory. Also the second try, after the phone was locked.
    func save() {
        guard !shots.isEmpty else { return }
        phase = .processing(0)
        let (shots, takenAt, masker) = (shots, takenAt, masker)
        let conditions = BodyScan.Conditions(camera: camera, lightEV: lightEV)
        let (progress, report) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        work = Task {
            let cutting = Task.detached(priority: .userInitiated) {
                defer { report.finish() }
                return try ScanProcessor.process(shots, takenAt: takenAt, conditions: conditions, mask: masker) { report.yield($0) }
            }
            await withTaskCancellationHandler {
                for await done in progress where !Task.isCancelled { phase = .processing(done) }
                do {
                    let scan = try await cutting.value
                    guard !Task.isCancelled else { return ScanFiles.clearPartials() }
                    try ScanStore.shared.add(scan)
                    self.shots = []
                    phase = .saved(scan.id)
                } catch {
                    guard !Task.isCancelled else { return }
                    switch error {
                    case ScanProcessor.Problem.noPerson:
                        fail("Couldn't cut you out", "More light and a plain wall behind you help.")
                    case ScanProcessor.Problem.missedPart:
                        fail(
                            "Missed part of the turn", "Some pictures didn't show all of you. More light and a plain wall behind you help.")
                    default:
                        fail("Couldn't save the scan", "Keep your iPhone unlocked and check it has free space.", canSaveAgain: true)
                    }
                }
            } onCancel: {
                cutting.cancel()
            }
        }
    }

    // MARK: Words

    /// The big line, readable from 2 m, and one small line under it.
    var words: (title: String, detail: String) {
        switch phase {
        case .starting: ("One moment", "Starting the camera")
        case .framing(.waiting(let issue)): issue.map(Self.words) ?? ("Hold still", "Facing the phone")
        case .framing(.counting(let count)): ("\(count)", "Then turn slowly to your right")
        case .framing(.go): ("Turn", "Slowly, to your right")
        case .turning(let turning):
            if let issue = turning.issue {
                Self.words(issue)
            } else if turning.isTooFast {
                ("Slower", "About half a minute all the way round")
            } else if turning.isStalled {
                ("Keep turning", turning.direction < 0 ? "To your left" : "To your right")
            } else {
                (turning.direction < 0 ? "Turn left" : "Turn right", "Slowly, arms where they are")
            }
        case .interrupted: ("Paused", "Something else is using the camera. The scan starts over when it's free.")
        case .processing: ("Done", "Cutting you out of the pictures")
        case .failed(let title, let message, _): (title, message)
        case .blocked, .saved: ("", "")
        }
    }

    static func words(_ issue: ScanIssue) -> (title: String, detail: String) {
        switch issue {
        case .phoneSideways: ("Stand the phone up", "Upright, not on its side")
        case .nobody: ("Step into view", "About 2 m from the phone")
        case .severalPeople: ("Only you", "Someone else is in the picture")
        case .cutOff: ("Show all of you", "Head to feet. Step back or tilt the phone.")
        case .tooClose: ("Step back", "About 2 m from the phone")
        case .tooFar: ("Come closer", "About 2 m from the phone")
        case .moveLeft: ("Move left", "Into the middle")
        case .moveRight: ("Move right", "Into the middle")
        case .tooDark: ("More light", "It's too dark to see you well")
        case .backlit: ("Light behind you", "Face the window or lamp instead")
        case .faceCamera: ("Face the phone", "Straight on")
        case .armsOut: ("Arms out a little", "So there's a gap at your sides")
        case .armsIn: ("Arms lower", "Just a little away from your sides")
        }
    }

    /// Says what the screen says, once it has been true long enough to be worth saying.
    private func guide() {
        switch phase {
        case .framing(.counting(let count)):
            voice.say(count == 3 ? "Hold still. 3" : "\(count)", now: true)
        case .turning(let turning):
            let words = words
            if turning.issue != nil || turning.isTooFast || turning.isStalled {
                voice.say("\(words.title). \(words.detail)")
            } else if turning.fills.allSatisfy({ $0 < 0.1 }) || turning.side == .front && turning.fills[2] == 0 {
                voice.say("Now turn slowly to your right.")
            } else {
                let name = turning.side == .front ? "Nearly there. Face the phone." : "\(turning.side.name.capitalized) side. Keep turning."
                voice.say(name, once: true)
            }
        default:
            let words = words
            voice.say("\(words.title). \(words.detail)")
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Plays a made-up person through the real recorder, words, cutting out and saving. Simulator only.
    func playSample() {
        phase = .framing(.waiting(.nobody))
        work = Task {
            let turn = ScanSamples.Turn(shape: .later)
            // Drawn ahead of time, so the screen moves as it would with a camera.
            let drawn = await Task.detached { turn.pictures(every: 5) }.value
            var recorder = ScanRecorder()
            var time = 0.0
            while !Task.isCancelled {
                let picture = drawn[Int((turn.degrees(at: time) / 5).rounded()) % drawn.count]
                let state = recorder.update(turn.reading(at: time)) { picture.jpeg }
                samplePicture = UIImage(data: picture.jpeg)
                if case .done(let shots) = state {
                    let masks = shots.map { shot in drawn.first { $0.jpeg == shot.picture }?.mask }
                    masker = { _, index in
                        guard let mask = masks[index] else { throw ScanProcessor.Problem.noPerson }
                        return mask
                    }
                }
                receive(state, lightEV: 6)
                switch state {
                case .done, .failed: return
                default: break
                }
                time += 0.15
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    #endif
}

extension ScanSide {
    var name: String {
        switch self {
        case .front: "Front"
        case .left: "Left"
        case .back: "Back"
        case .right: "Right"
        }
    }
}

/// Spoken guidance, for when the screen is 2 m away or behind you. Plays over the silent switch, because it's only on
/// while its toggle is. Everything runs on its own queue: loading a voice can take seconds, and must not hold up the
/// camera or the countdown.
nonisolated final class ScanVoice: @unchecked Sendable {
    private let queue = DispatchQueue(label: "azfit.scan-voice")

    // Only touched on `queue`.
    private let speech = AVSpeechSynthesizer()
    private var voice: AVSpeechSynthesisVoice?
    private var isOn = true
    private var isActive = false
    private var said = ""
    private var saidAt = Date.distantPast
    private var pending = ""
    private var pendingSince = Date.distantPast

    func turn(on: Bool) {
        queue.async {
            self.isOn = on
            if !on { self.silence() }
        }
    }

    /// Speaks `text` if it has stayed the thing to say for a moment, again every 8 seconds (unless `once`). `now`
    /// cuts off what's being said.
    func say(_ text: String, now: Bool = false, once: Bool = false) {
        let asked = Date.now
        queue.async {
            if self.isOn, self.voice == nil { self.voice = AVSpeechSynthesisVoice(language: "en-US") }
            // Old news by the time the voice had loaded.
            guard self.isOn, Date.now.timeIntervalSince(asked) < 0.8 else { return }
            self.speak(text, now: now, once: once)
        }
    }

    func stop() { queue.async { self.silence() } }

    private func speak(_ text: String, now: Bool, once: Bool) {
        if text == said, once || now || Date.now.timeIntervalSince(saidAt) < 8 { return }
        if !now {
            if text != pending {
                pending = text
                pendingSince = .now
            }
            guard Date.now.timeIntervalSince(pendingSince) > 0.6, !speech.isSpeaking else { return }
        } else if speech.isSpeaking {
            speech.stopSpeaking(at: .immediate)
        }
        if !isActive {
            isActive = true
            let audio = AVAudioSession.sharedInstance()
            try? audio.setCategory(.playback, mode: .voicePrompt, options: .duckOthers)
            try? audio.setActive(true)
        }
        said = text
        saidAt = .now
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        speech.speak(utterance)
    }

    private func silence() {
        said = ""
        pending = ""
        guard isActive else { return }
        speech.stopSpeaking(at: .immediate)
        isActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
