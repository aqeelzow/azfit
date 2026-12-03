import AVFoundation
import AZMath
import AZModel
import CoreImage
import SwiftUI
import UIKit
import Vision

/// The camera for a body scan. Frames, Vision and the recorder all live on one serial queue, off the main actor, and
/// only what the screen needs comes out of `updates`.
nonisolated final class ScanCamera: NSObject, @unchecked Sendable {
    enum Problem: Sendable { case denied, unavailable }

    enum Update: Sendable {
        case state(ScanRecorder.State, lightEV: Double?)
        /// A call, another app, or the app going to the background. The turn so far is dropped.
        case interrupted
        case resumed
        case failed
        case tooHot
    }

    let session = AVCaptureSession()
    let updates: AsyncStream<Update>

    private let sink: AsyncStream<Update>.Continuation
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "azfit.scan-camera", qos: .userInitiated)
    private let images = CIContext(options: [.cacheIntermediates: false])
    private let poses = VNDetectHumanBodyPoseRequest()
    private let people = VNGeneratePersonSegmentationRequest()

    // Only touched on `queue`.
    private var device: AVCaptureDevice?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var recorder: ScanRecorder?
    private var lastAnalysis = 0.0
    private var analysed = 0
    private var body: ScanBox?
    private var light: ScanLight?
    private var observers: [any NSObjectProtocol] = []

    override init() {
        (updates, sink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
        super.init()
        people.qualityLevel = .fast
        people.outputPixelFormat = kCVPixelFormatType_OneComponent8
    }

    /// Whether this device has a camera at all. The simulator doesn't.
    static var isAvailable: Bool { AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil }

    /// Asks for the camera the first time, then starts looking for the person. Nil when it's running. Also switches
    /// cameras, and starts over after a turn.
    func start(_ camera: BodyScan.Conditions.Camera) async -> Problem? {
        guard Self.isAvailable else { return .unavailable }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return .denied }
        default: return .denied
        }
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.run(camera) ? nil : .unavailable) }
        }
    }

    /// Stops the camera and drops any pictures held.
    func stop() {
        queue.async {
            self.recorder = nil
            self.observers.forEach(NotificationCenter.default.removeObserver)
            self.observers = []
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    // MARK: Setting up

    private func run(_ camera: BodyScan.Conditions.Camera) -> Bool {
        let position: AVCaptureDevice.Position = camera == .front ? .front : .back
        if device?.position != position, !configure(position) { return false }
        startOver()
        observe()
        if !session.isRunning { session.startRunning() }
        return session.isRunning
    }

    private func configure(_ position: AVCaptureDevice.Position) -> Bool {
        // Center Stage crops and follows the person, which would change their size from frame to frame.
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
            let input = try? AVCaptureDeviceInput(device: device)
        else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.sessionPreset = .hd1920x1080
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        if !session.outputs.contains(output) {
            guard session.canAddOutput(output) else { return false }
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
            output.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(output)
        }
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            // Left and right have to mean the person's own, so the pictures are never mirrored (the preview is).
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        self.device = device
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        return true
    }

    /// Back to finding the person, with the camera adjusting itself again.
    private func startOver() {
        recorder = ScanRecorder()
        body = nil
        light = nil
        analysed = 0
        adjust { device in
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            // A turning person blurs at anything slower.
            let shortest = device.activeFormat.minExposureDuration
            let longest = device.activeFormat.maxExposureDuration
            device.activeMaxExposureDuration = min(max(CMTime(value: 1, timescale: 60), shortest), longest)
        }
    }

    /// Holds exposure, colour and focus still, so every side of the body is lit the same in the model.
    private func lock() {
        adjust { device in
            if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
            if device.isWhiteBalanceModeSupported(.locked) { device.whiteBalanceMode = .locked }
            if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
        }
    }

    private func adjust(_ change: (AVCaptureDevice) -> Void) {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        change(device)
        device.unlockForConfiguration()
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        func watch(_ name: Notification.Name, _ change: @escaping @Sendable (ScanCamera) -> Void) -> any NSObjectProtocol {
            center.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                guard let self else { return }
                queue.async { change(self) }
            }
        }
        observers = [
            watch(AVCaptureSession.wasInterruptedNotification) { camera in
                camera.recorder = nil
                camera.sink.yield(.interrupted)
            },
            watch(AVCaptureSession.interruptionEndedNotification) { camera in
                camera.startOver()
                camera.sink.yield(.resumed)
            },
            watch(AVCaptureSession.runtimeErrorNotification) { camera in
                camera.recorder = nil
                camera.sink.yield(.failed)
            },
        ]
    }

    // MARK: Looking

    private func analyse(_ buffer: CVPixelBuffer, at time: Double) {
        guard var recorder else { return }
        let aspect = Double(CVPixelBufferGetWidth(buffer)) / Double(CVPixelBufferGetHeight(buffer))
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
        // The silhouette checks the framing and light before the turn. During it the pose is enough, and cooler.
        let measures = !recorder.isTurning && analysed.isMultiple(of: 3)
        guard (try? handler.perform(measures ? [poses, people] : [poses])) != nil else { return }
        if measures, let mask = people.results?.first?.pixelBuffer { measure(mask, against: buffer, aspect: aspect) }

        let found = (poses.results ?? []).compactMap { Self.pose($0, aspect: aspect) }
            .filter { $0.torso != nil || $0.joints.values.count { $0.confidence >= ScanPose.minConfidence } >= 6 }
        let main = found.max { ($0.torso ?? 0) < ($1.torso ?? 0) }
        // A reflection or a poster much smaller than the person isn't company.
        let company = found.filter { ($0.torso ?? 0) > (main?.torso ?? 0) * 0.5 }
        let reading = ScanReading(
            time: time, aspect: aspect, people: main == nil ? 0 : max(company.count, 1), pose: main,
            body: recorder.isTurning ? nil : body, light: light)

        let wasTurning = recorder.isTurning
        let state = recorder.update(reading) { picture(buffer) }
        if recorder.isTurning, !wasTurning { lock() }
        sink.yield(.state(state, lightEV: light?.ev))
        switch state {
        case .done, .failed: self.recorder = nil
        default: self.recorder = recorder
        }
    }

    private static func pose(_ observation: VNHumanBodyPoseObservation, aspect: Double) -> ScanPose? {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }
        let names: [(ScanPose.Joint, VNHumanBodyPoseObservation.JointName)] = [
            (.nose, .nose), (.leftEar, .leftEar), (.rightEar, .rightEar), (.neck, .neck), (.leftShoulder, .leftShoulder),
            (.rightShoulder, .rightShoulder), (.leftElbow, .leftElbow), (.rightElbow, .rightElbow), (.leftWrist, .leftWrist),
            (.rightWrist, .rightWrist), (.root, .root), (.leftHip, .leftHip), (.rightHip, .rightHip), (.leftKnee, .leftKnee),
            (.rightKnee, .rightKnee),
            (.leftAnkle, .leftAnkle), (.rightAnkle, .rightAnkle),
        ]
        var joints: [ScanPose.Joint: ScanPose.Point] = [:]
        for (joint, name) in names {
            guard let point = points[name], point.confidence > 0 else { continue }
            joints[joint] = .init(x: point.location.x * aspect, y: 1 - point.location.y, confidence: Double(point.confidence))
        }
        return joints.isEmpty ? nil : ScanPose(joints: joints)
    }

    /// The silhouette's box, and how bright the person is against the room.
    private func measure(_ mask: CVPixelBuffer, against buffer: CVPixelBuffer, aspect: Double) {
        guard let person = ScanProcessor.silhouette(mask)?.keepingLargestRegion(), let bounds = person.bounds(),
            bounds.height > person.height / 8
        else {
            body = nil
            light = nil
            return
        }
        let (across, down) = (aspect / Double(person.width), 1 / Double(person.height))
        body = ScanBox(
            minX: Double(bounds.minX) * across, minY: Double(bounds.minY) * down, maxX: Double(bounds.maxX + 1) * across,
            maxY: Double(bounds.maxY + 1) * down)

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let (width, height) = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer))
        var (inside, insideCount, outside, outsideCount) = (0, 0, 0, 0)
        for y in Swift.stride(from: 0, to: person.height, by: 3) {
            for x in Swift.stride(from: 0, to: person.width, by: 3) {
                let luma = Int(
                    base.load(fromByteOffset: y * height / person.height * stride + x * width / person.width, as: UInt8.self))
                if person.pixels[y * person.width + x] > 128 {
                    inside += luma
                    insideCount += 1
                } else {
                    outside += luma
                    outsideCount += 1
                }
            }
        }
        light = ScanLight(
            person: Double(inside) / Double(max(insideCount, 1)) / 255, background: Double(outside) / Double(max(outsideCount, 1)) / 255,
            ev: exposureValue())
    }

    /// The scene's brightness from how the camera exposed it, at ISO 100.
    private func exposureValue() -> Double? {
        guard let device, device.iso > 0, device.lensAperture > 0, device.exposureDuration.seconds > 0 else { return nil }
        let aperture = Double(device.lensAperture)
        return log2(aperture * aperture / device.exposureDuration.seconds * 100 / Double(device.iso))
    }

    /// The frame as a JPEG held in memory, never on disk.
    private func picture(_ buffer: CVPixelBuffer) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return autoreleasepool {
            images.jpegRepresentation(
                of: CIImage(cvPixelBuffer: buffer), colorSpace: space,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92])
        }
    }
}

nonisolated extension ScanCamera: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard recorder != nil, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let heat = ProcessInfo.processInfo.thermalState
        if heat == .critical {
            recorder = nil
            sink.yield(.tooHot)
            return
        }
        // Eight looks a second follow a slow turn. Fewer when the phone is warm.
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard time - lastAnalysis >= (heat == .serious ? 0.2 : 0.12) else { return }
        lastAnalysis = time
        if let angle = rotation?.videoRotationAngleForHorizonLevelCapture, connection.videoRotationAngle != angle,
            recorder?.isTurning == false, connection.isVideoRotationAngleSupported(angle)
        {
            connection.videoRotationAngle = angle
            return
        }
        autoreleasepool { analyse(buffer, at: time) }
        analysed += 1
    }
}

/// What the scan camera sees, filling the screen. The front camera is mirrored, like a mirror.
struct BodyScanPreview: UIViewRepresentable {
    let session: AVCaptureSession
    /// Changes when the camera does, so the preview turns with the new one.
    let camera: BodyScan.Conditions.Camera

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) { view.follow(camera) }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        // The layer is always the class above.
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private var coordinator: AVCaptureDevice.RotationCoordinator?
        private var observation: NSKeyValueObservation?
        private var camera: BodyScan.Conditions.Camera?

        func follow(_ camera: BodyScan.Conditions.Camera) {
            guard camera != self.camera,
                let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: camera == .front ? .front : .back)
            else { return }
            self.camera = camera
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
            self.coordinator = coordinator
            observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.turn() }
            }
        }

        private func turn() {
            guard let angle = coordinator?.videoRotationAngleForHorizonLevelPreview, let connection = preview.connection,
                connection.isVideoRotationAngleSupported(angle)
            else { return }
            connection.videoRotationAngle = angle
        }
    }
}
