@preconcurrency import ARKit
import AVFoundation
import AZMath
import AZModel
import CoreImage
import RealityKit
import SwiftUI

/// The live view owns its AR session. Selected frames are downsampled immediately.
struct FoodScanView: View {
    let back: () -> Void
    let finish: (Data, MealVolume) -> Void
    @State private var view: ARView?
    @State private var center: simd_float4x4?
    @State private var radius: Float?
    @State private var message = "Finding the table. Move slowly with the whole plate in view."
    @State private var progress = 0.0
    static let plateDiameterKey = "mealPhotoPlateDiameterCm"
    @AppStorage(Self.plateDiameterKey) private var plateDiameter = 0.0
    @State private var editingDiameter = false
    @State private var diameterText = ""

    @State private var denied = false
    @State private var stopped = false
    @State private var generation = 0
    #if DEBUG && targetEnvironment(simulator)
    @State private var showingFixture = false
    #endif

    var body: some View {
        ZStack {
            AZColor.background.ignoresSafeArea()
            if let view {
                FoodScanPreview(view: view).ignoresSafeArea()
                    .onTapGesture(coordinateSpace: .local) { point in mark(point, in: view) }
            }
            VStack(alignment: .leading, spacing: 14) {
                Text("Scan").font(.az(24, .heavy))
                Text(message).font(.az(16))
                if radius != nil { ProgressView(value: progress).tint(AZColor.accent) }
                if denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: settings)
                }
                if radius == nil || stopped {
                    Button(plateDiameter > 0 ? "Photo Plate: \(plateDiameter.formatted()) cm" : "Set Plate Diameter for Photos") {
                        diameterText = plateDiameter > 0 ? plateDiameter.formatted() : ""
                        editingDiameter = true
                    }
                }
                Button("Photo Mode", action: back)
                if stopped && ARWorldTrackingConfiguration.isSupported {
                    Button("Try Scan Again") { generation += 1 }
                }
                #if DEBUG && targetEnvironment(simulator)
                Button("View Synthetic Result") {
                    showingFixture = true
                    generation += 1
                }
                #endif
            }
            .foregroundStyle(AZColor.ink).padding(AZSpacing.gutter)
            .background(AZColor.card, in: .rect(cornerRadius: 20))
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(AZSpacing.gutter)
        }
        .tint(AZColor.accent)
        .alert("Plate Diameter for Photos", isPresented: $editingDiameter) {
            TextField("Centimetres", text: $diameterText).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            if plateDiameter > 0 { Button("Clear") { plateDiameter = 0 } }
            Button("Save") {
                if let value = enteredDiameter { plateDiameter = value }
            }.disabled(enteredDiameter == nil)
        } message: {
            Text("Measure across the center of your usual plate, rim to rim. Div can use it as a ruler in single photos.")
        }
        .task(id: generation) { await run() }
        .onDisappear {
            view?.session.pause()
            view = nil
        }
    }

    private var enteredDiameter: Double? {
        guard let value = try? Double(diameterText, format: .number), value.isFinite, value > 0 else { return nil }
        return value
    }

    private func mark(_ point: CGPoint, in view: ARView) {
        guard !stopped, radius == nil, let hit = view.raycast(from: point, allowing: .existingPlaneGeometry, alignment: .horizontal).first
        else { return }
        if let center {
            let local = center.inverse * hit.worldTransform.columns.3
            let r = hypot(local.x, local.z)
            guard abs(local.y) < 0.015, (0.065...0.19).contains(r) else {
                message = "Tap the exposed rim of the same flat plate."
                return
            }
            radius = r
            message = "Plate marked. Pan slowly around it for about 5 seconds, keeping the whole plate in view."
        } else {
            center = hit.worldTransform
            message = "Tap the exposed rim. Use Photo Mode for bowls, liquids or clear containers."
        }
    }

    private func run() async {
        center = nil
        radius = nil
        stopped = false
        denied = false
        progress = 0
        #if DEBUG && targetEnvironment(simulator)
        if showingFixture {
            showingFixture = false
            message = "Measuring a synthetic test plate."
            if let volume = await ScanPixels.fixture(), !Task.isCancelled {
                finish(Data(), volume)
            }
            return
        }
        #endif
        guard ARWorldTrackingConfiguration.isSupported else {
            message = "Food scanning needs a real iPhone with world tracking. Choose Photo Mode to use a library image."
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video), !Task.isCancelled else {
            denied = true
            message = "Allow camera access in Settings to scan a plate."
            return
        }
        // LiDAR phones measure depth directly. The others need the on-device depth model.
        guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) || ScanPixels.modelReady else {
            message = "The depth model couldn’t load on this iPhone. Use Photo Mode."
            return
        }
        let preview = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { config.frameSemantics.insert(.sceneDepth) }
        preview.session.run(config)
        view = preview
        defer {
            preview.session.pause()
            if view === preview { view = nil }
        }
        var frames: [FoodScanFrame] = []
        var positions: [SIMD2<Float>] = []
        var bearings: [Float] = []
        var best = -Float.infinity
        var jpeg: Data?
        let started = Date()
        var previousTimestamp = -Double.infinity
        var sweepStart: Date?
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            if Date().timeIntervalSince(sweepStart ?? started) > (sweepStart == nil ? 60 : 20) { break }
            guard let frame = preview.session.currentFrame else { continue }
            guard case .normal = frame.camera.trackingState else {
                if !frames.isEmpty {
                    frames.removeAll()
                    stopped = true
                    message = "Tracking was lost. Try again with more light, or choose Photo Mode."
                    return
                }
                message = "Tracking is limited. Move slowly and keep the table in view."
                continue
            }
            if let light = frame.lightEstimate, light.ambientIntensity < 220 {
                message = "Add more light to the plate."
                continue
            }
            guard let center else {
                let plane = preview.raycast(
                    from: CGPoint(x: preview.bounds.midX, y: preview.bounds.midY), allowing: .existingPlaneGeometry, alignment: .horizontal
                ).first
                message =
                    plane == nil
                    ? "Finding the table. Move slowly with the whole plate in view."
                    : "Flat plate only. Tap its center, then its exposed rim."
                continue
            }
            guard let radius, frame.timestamp - previousTimestamp >= 0.3 else { continue }
            if sweepStart == nil { sweepStart = Date() }
            let camera = frame.camera
            let t = center.inverse * camera.transform.columns.3
            let position = SIMD2(t.x, t.z)
            let elevation = atan2(t.y, hypot(t.x, t.z)) * 180 / .pi
            guard (20...70).contains(elevation) else {
                message = "Hold the phone about 30 to 45 degrees above the plate."
                continue
            }
            let bearing = positions.first.map { FoodOrbit.angle(from: $0, to: position) } ?? 0
            if let last = positions.last, simd_distance(last, position) > 0.15 {
                message = "Moving too fast. Return toward the last view."
                continue
            }
            // Frames are picked by angle around the plate, about every 5 degrees.
            guard bearings.allSatisfy({ abs($0 - bearing) >= 5 }) else { continue }
            let transform = camera.transform.inverse * center
            let k = camera.intrinsics
            let size = camera.imageResolution
            guard
                [SIMD2<Float>(radius, radius), SIMD2(-radius, radius), SIMD2(radius, -radius), SIMD2(-radius, -radius)].allSatisfy({
                    corner in
                    let p = transform * SIMD4(corner.x, 0, corner.y, 1)
                    let x = k.columns.2.x - k.columns.0.x * p.x / p.z
                    let y = k.columns.2.y + k.columns.1.y * p.y / p.z
                    return p.z < -0.15 && x > 4 && y > 4 && x < Float(size.width) - 4 && y < Float(size.height) - 4
                })
            else {
                message = "Step back until the whole plate is in view."
                continue
            }
            guard let sample = await ScanPixels.copy(frame, transform: transform, previousScore: best), !Task.isCancelled else { continue }
            previousTimestamp = frame.timestamp
            positions.append(position)
            bearings.append(bearing)
            frames.append(sample.frame)
            if let photo = sample.photo {
                jpeg = photo
                best = sample.score
            }
            let span = (bearings.max() ?? 0) - (bearings.min() ?? 0)
            progress = min(Double(span / 65), Double(frames.count) / 8, 1)
            message = "Keep panning slowly around the plate. Keep the plate still."
            if frames.count >= 14 || (frames.count >= 8 && span >= 65) { break }
        }
        preview.session.pause()
        guard !Task.isCancelled else { return }
        message = "Measuring the food from every view."
        if let radius, let jpeg,
            let volume = await ScanPixels.measure(frames, radius: radius), !Task.isCancelled
        {
            finish(jpeg, volume)
        } else {
            stopped = true
            message = "Couldn’t measure the food reliably. Use Photo Mode or weigh the food on a kitchen scale."
        }
    }
}

private struct FoodScanPreview: UIViewRepresentable {
    let view: ARView
    func makeUIView(context: Context) -> ARView { view }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

private nonisolated enum ScanPixels {
    struct Sample: Sendable {
        let frame: FoodScanFrame
        let score: Float
        let photo: Data?
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Five overhead depth views of a 10 by 10 by 4 cm block on a 4 mm plate.
    @concurrent static func fixture() async -> MealVolume? {
        let width = 160
        let focal: Float = 205
        let frames = (-2...2).map { i in
            let x = Float(i) * 0.03
            var pose = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
            pose.columns.3 = SIMD4(x, 0.48, 0, 1)
            let depth: [Float] = (0..<width * width).map { pixel in
                let top: Float = 0.436
                let localX = x + Float(pixel % width - 80) * top / focal
                let localZ = Float(pixel / width - 80) * top / focal
                return abs(localX) <= 0.05 && abs(localZ) <= 0.05 ? top : 0.476
            }
            return FoodScanFrame(
                cameraFromPlate: pose.inverse, intrinsics: SIMD4(focal, focal, 80, 80), width: width, height: width,
                gray: [UInt8](repeating: 128, count: depth.count), depth: depth)
        }
        return FoodHeightMap.measure(frames: frames, radius: 0.12)
    }
    #endif

    static var modelReady: Bool { FoodDepthModel.isAvailable }

    @concurrent static func measure(_ frames: [FoodScanFrame], radius: Float) async -> MealVolume? {
        FoodHeightMap.measure(frames: frames, radius: radius)
    }

    @concurrent static func copy(_ frame: ARFrame, transform: simd_float4x4, previousScore: Float) async -> Sample? {
        let buffer = frame.capturedImage
        let width = 320
        let original = CVPixelBufferGetWidthOfPlane(buffer, 0)
        guard original > 0 else { return nil }
        let height = width * CVPixelBufferGetHeightOfPlane(buffer, 0) / original
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let ptr = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        var gray = [UInt8](repeating: 0, count: width * height)
        var contrast: Float = 0
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let sx0 = x * original / width
                let sx1 = max(sx0 + 1, (x + 1) * original / width)
                let sy0 = y * CVPixelBufferGetHeightOfPlane(buffer, 0) / height
                let sy1 = max(sy0 + 1, (y + 1) * CVPixelBufferGetHeightOfPlane(buffer, 0) / height)
                var sum = 0
                var count = 0
                for sy in sy0..<min(sy1, CVPixelBufferGetHeightOfPlane(buffer, 0)) {
                    for sx in sx0..<min(sx1, original) {
                        sum += Int(ptr[sy * stride + sx])
                        count += 1
                    }
                }
                gray[i] = UInt8(sum / max(count, 1))
                if x > 0 { contrast += Float(abs(Int(gray[i]) - Int(gray[i - 1]))) }
            }
        }
        var depth: [Float] = []
        if let map = frame.sceneDepth?.depthMap {
            CVPixelBufferLockBaseAddress(map, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
            if let d = CVPixelBufferGetBaseAddress(map)?.assumingMemoryBound(to: Float.self) {
                depth = gray.indices.map { i in
                    d[
                        (i / width * CVPixelBufferGetHeight(map) / height) * (CVPixelBufferGetBytesPerRow(map) / 4) + (i % width)
                            * CVPixelBufferGetWidth(map) / width]
                }
            }
        }
        let k = frame.camera.intrinsics
        let scale = Float(width) / Float(original)
        var disparity: [Float] = []
        if depth.isEmpty {
            disparity = FoodDepthModel.disparity(of: CIImage(cvPixelBuffer: buffer), width: width, height: height) ?? []
            guard !disparity.isEmpty else { return nil }
        }
        let f = FoodScanFrame(
            cameraFromPlate: transform, intrinsics: SIMD4(k.columns.0.x, k.columns.1.y, k.columns.2.x, k.columns.2.y) * scale, width: width,
            height: height, gray: gray, depth: depth, disparity: disparity)
        var photo: Data?
        if contrast > previousScore {
            let im = CIImage(cvPixelBuffer: buffer).oriented(.right)
            let resized = im.transformed(by: CGAffineTransform(scaleX: 1000 / im.extent.height, y: 1000 / im.extent.height))
            photo = CIContext().jpegRepresentation(of: resized, colorSpace: CGColorSpaceCreateDeviceRGB(), options: [:])
        }
        return Sample(frame: f, score: contrast, photo: photo)
    }
}
