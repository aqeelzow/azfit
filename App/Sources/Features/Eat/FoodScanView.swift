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
    @State private var cue = ScanCue.finding
    @State private var overlay: MarkerOverlay?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            VStack(spacing: 0) {
                cueView.padding(.top, 20).padding(.horizontal, AZSpacing.gutter)
                Spacer(minLength: 0)
            }
            if cue == .tapCenter || cue == .tapRim || cue == .rimMiss {
                CueSymbol(symbol: "hand.tap", motion: .pulse, size: 56, still: reduceMotion)
                    .foregroundStyle(AZColor.accent).padding(20)
                    .background(AZColor.card, in: .rect(cornerRadius: 20))
                    .offset(y: -40).allowsHitTesting(false).accessibilityHidden(true)
            }
            actions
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
        .onChange(of: cue) { _, new in AccessibilityNotification.Announcement(new.title).post() }
        .task(id: generation) { await run() }
        .onDisappear {
            overlay?.stop()
            view?.session.pause()
            view = nil
        }
    }

    private var enteredDiameter: Double? {
        guard let value = try? Double(diameterText, format: .number), value.isFinite, value > 0 else { return nil }
        return value
    }

    /// The cue sits on the camera view, above the plate area, so it reads at a glance.
    private var cueView: some View {
        VStack(spacing: 8) {
            if cue == .measuring {
                ProgressView().controlSize(.large).tint(.white).frame(height: 44)
            } else {
                CueSymbol(symbol: cue.symbol, motion: cue.motion, size: 44, still: reduceMotion)
            }
            Text(cue.title).font(.az(23, .heavy)).multilineTextAlignment(.center).lineLimit(2)
            if let detail = cue.detail {
                Text(detail).font(.az(15)).multilineTextAlignment(.center).opacity(0.8)
            }
            if radius != nil && !stopped && cue != .measuring {
                ProgressView(value: progress).tint(.white).scaleEffect(x: 1, y: 1.5).frame(width: 220)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22).padding(.vertical, 16)
        .background(AZColor.Camera.card, in: .rect(cornerRadius: 24))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cue.title)
        .accessibilityValue(cue.detail ?? "")
        .allowsHitTesting(false)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: settings).font(.az(13, .semibold)).foregroundStyle(.white)
            }
            HStack(spacing: 8) {
                pill("Photo Mode", back)
                if radius == nil || stopped {
                    pill(plateDiameter > 0 ? "Plate: \(plateDiameter.formatted()) cm" : "Plate Diameter") {
                        diameterText = plateDiameter > 0 ? plateDiameter.formatted() : ""
                        editingDiameter = true
                    }
                }
                if stopped && ARWorldTrackingConfiguration.isSupported {
                    pill("Try Scan Again") { generation += 1 }
                }
                #if DEBUG && targetEnvironment(simulator)
                pill("Synthetic") {
                    showingFixture = true
                    generation += 1
                }
                #endif
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(AZSpacing.gutter)
    }

    private func pill(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.az(13, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12).frame(height: 34)
                .foregroundStyle(.white).background(AZColor.Camera.card, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private func mark(_ point: CGPoint, in view: ARView) {
        guard !stopped, radius == nil, let hit = view.raycast(from: point, allowing: .existingPlaneGeometry, alignment: .horizontal).first
        else { return }
        if let center {
            let local = center.inverse * hit.worldTransform.columns.3
            let r = hypot(local.x, local.z)
            guard abs(local.y) < 0.015, (0.065...0.19).contains(r) else {
                cue = .rimMiss
                return
            }
            radius = r
            overlay?.radius = r
            cue = .panning
        } else {
            center = hit.worldTransform
            overlay?.plate = hit.worldTransform
            cue = .tapRim
        }
    }

    private func run() async {
        center = nil
        radius = nil
        stopped = false
        denied = false
        progress = 0
        overlay = nil
        cue = .finding
        #if DEBUG && targetEnvironment(simulator)
        if showingFixture {
            showingFixture = false
            cue = .measuring
            if let volume = await ScanPixels.fixture(), !Task.isCancelled {
                finish(Data(), volume)
            }
            return
        }
        #endif
        guard ARWorldTrackingConfiguration.isSupported else {
            cue = .problem("Scan Not Available", "Food scanning needs an iPhone with world tracking. Use Photo Mode.")
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video), !Task.isCancelled else {
            denied = true
            cue = .problem("Camera Access Off", "Allow camera access in Settings to scan a plate.")
            return
        }
        // LiDAR phones measure depth directly. The others need the on-device depth model.
        guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) || ScanPixels.modelReady else {
            cue = .problem("Depth Model Missing", "The depth model couldn’t load on this iPhone. Use Photo Mode.")
            return
        }
        let preview = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { config.frameSemantics.insert(.sceneDepth) }
        preview.session.run(config)
        let markers = MarkerOverlay(view: preview)
        overlay = markers
        view = preview
        defer {
            markers.stop()
            preview.session.pause()
            if view === preview { view = nil }
            if overlay === markers { overlay = nil }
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
                    cue = .problem("Tracking Lost", "Try again with more light, or use Photo Mode.")
                    return
                }
                cue = .limited
                continue
            }
            if let light = frame.lightEstimate, light.ambientIntensity < 220 {
                cue = .light
                continue
            }
            guard let center else {
                let plane = preview.raycast(
                    from: CGPoint(x: preview.bounds.midX, y: preview.bounds.midY), allowing: .existingPlaneGeometry, alignment: .horizontal
                ).first
                cue = plane == nil ? .finding : .tapCenter
                continue
            }
            guard let radius, frame.timestamp - previousTimestamp >= 0.3 else { continue }
            if sweepStart == nil { sweepStart = Date() }
            let camera = frame.camera
            let t = center.inverse * camera.transform.columns.3
            let position = SIMD2(t.x, t.z)
            let elevation = atan2(t.y, hypot(t.x, t.z)) * 180 / .pi
            guard (20...70).contains(elevation) else {
                cue = elevation < 20 ? .higher : .lower
                continue
            }
            let bearing = positions.first.map { FoodOrbit.angle(from: $0, to: position) } ?? 0
            if let last = positions.last, simd_distance(last, position) > 0.15 {
                cue = .tooFast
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
                cue = .stepBack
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
            cue = .panning
            if frames.count >= 14 || (frames.count >= 8 && span >= 65) { break }
        }
        markers.stop()
        preview.session.pause()
        guard !Task.isCancelled else { return }
        cue = .measuring
        var result: Result<MealVolume, FoodDepthFusion.Rejection>?
        if let radius { result = await ScanPixels.measure(frames, radius: radius) }
        #if DEBUG
        if let radius { await ScanPixels.dump(frames, radius: radius, result: result, jpeg: jpeg) }
        #endif
        guard !Task.isCancelled else { return }
        if let jpeg, case .success(let volume) = result {
            finish(jpeg, volume)
        } else {
            stopped = true
            let why =
                if case .failure(let rejection) = result { ScanPixels.hint(rejection, frames: frames.count) } else {
                    "No clear photo was kept."
                }
            cue = .problem("Couldn’t Measure the Food", why)
        }
    }
}

/// What the scan card shows: a big symbol and a few words. Details only where words add something.
private enum ScanCue: Equatable {
    case finding, tapCenter, tapRim, rimMiss, panning, tooFast, higher, lower, stepBack, light, limited, measuring
    case problem(String, String)

    enum Motion { case pulse, wiggle, rotate }

    var symbol: String {
        switch self {
        case .finding: "iphone.gen3.motion"
        case .tapCenter, .tapRim, .rimMiss: "hand.tap"
        case .panning: "arrow.trianglehead.counterclockwise.rotate.90"
        case .tooFast: "tortoise"
        case .higher: "arrow.up.to.line"
        case .lower: "arrow.down.to.line"
        case .stepBack: "arrow.down.right.and.arrow.up.left"
        case .light: "lightbulb"
        case .limited: "viewfinder"
        case .measuring: "hourglass"
        case .problem: "exclamationmark.triangle"
        }
    }

    var motion: Motion {
        switch self {
        case .finding, .limited, .tooFast: .wiggle
        case .panning: .rotate
        default: .pulse
        }
    }

    var title: String {
        switch self {
        case .finding: "Move Slowly Over the Table"
        case .tapCenter: "Tap the Middle of the Plate"
        case .tapRim, .rimMiss: "Tap the Edge of the Plate"
        case .panning: "Walk Slowly Around the Plate"
        case .tooFast: "Slow Down"
        case .higher: "Hold the Phone Higher"
        case .lower: "Tilt the Phone Down"
        case .stepBack: "Step Back"
        case .light: "More Light"
        case .limited: "Move Slowly"
        case .measuring: "Measuring"
        case .problem(let title, _): title
        }
    }

    var detail: String? {
        switch self {
        case .tapCenter: "Flat plates only."
        case .tapRim: "Bowls and liquids need Photo Mode."
        case .rimMiss: "Tap the exposed rim of the same flat plate."
        case .tooFast: "Return toward the last view."
        case .higher, .lower: "Aim 30 to 45 degrees above the plate."
        case .stepBack: "Keep the whole plate in view."
        case .limited: "Keep the table in view."
        case .problem(_, let detail): detail
        default: nil
        }
    }
}

private struct CueSymbol: View {
    let symbol: String
    let motion: ScanCue.Motion
    let size: CGFloat
    let still: Bool

    var body: some View {
        let image = Image(systemName: symbol).font(.system(size: size, weight: .semibold))
        switch motion {
        case .pulse: image.symbolEffect(.pulse, options: .repeating, isActive: !still)
        case .wiggle: image.symbolEffect(.wiggle, options: .repeating, isActive: !still)
        case .rotate: image.symbolEffect(.rotate, options: .repeating, isActive: !still)
        }
    }
}

private nonisolated struct Crosshair: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// The crosshair and plate brackets live inside the ARView, so `ARView.project` points share their coordinate
/// space whatever the safe area does. A display link moves them every frame at up to 30 Hz.
private final class MarkerOverlay: UIView {
    var plate: simd_float4x4?
    var radius: Float?
    private weak var arView: ARView?
    private var link: CADisplayLink?
    private let crosshair = CAShapeLayer()
    private let brackets = CAShapeLayer()

    init(view: ARView) {
        arView = view
        super.init(frame: view.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        for layer in [brackets, crosshair] {
            layer.fillColor = nil
            layer.lineWidth = 3
            layer.lineCap = .round
            layer.isHidden = true
            self.layer.addSublayer(layer)
        }
        brackets.strokeColor = UIColor.white.withAlphaComponent(0.9).cgColor
        crosshair.strokeColor = UIColor.white.cgColor
        crosshair.shadowColor = UIColor.black.cgColor
        crosshair.shadowOpacity = 0.5
        crosshair.shadowRadius = 2
        crosshair.shadowOffset = .zero
        view.addSubview(self)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    required init?(coder: NSCoder) { nil }

    /// Hides the markers for good: the AR view is no longer live.
    func stop() {
        link?.invalidate()
        link = nil
        removeFromSuperview()
    }

    @objc private func tick() {
        guard let arView, arView.window != nil, arView.session.currentFrame != nil else {
            apply(nil, nil)
            return
        }
        var mark: CGPoint?
        var rect: CGRect?
        if let plate {
            let o = plate.columns.3
            mark = arView.project(SIMD3(o.x, o.y, o.z))
            if let radius {
                // Points around the plate rim, in plate-local x and z, then the box that holds them.
                let points = (0..<32).compactMap { i -> CGPoint? in
                    let a = Float(i) * 2 * .pi / 32
                    let w = plate * SIMD4(radius * cos(a), 0, radius * sin(a), 1)
                    return arView.project(SIMD3(w.x, w.y, w.z))
                }
                if points.count == 32 {
                    let xs = points.map(\.x)
                    let ys = points.map(\.y)
                    if let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() {
                        rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                    }
                }
            }
        }
        apply(mark, rect)
    }

    private func apply(_ mark: CGPoint?, _ rect: CGRect?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        crosshair.isHidden = mark == nil
        if let mark {
            crosshair.path = Crosshair().path(in: CGRect(x: mark.x - 14, y: mark.y - 14, width: 28, height: 28)).cgPath
        }
        brackets.isHidden = rect == nil
        if let rect { brackets.path = Brackets().path(in: rect).cgPath }
        CATransaction.commit()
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

    @concurrent static func measure(_ frames: [FoodScanFrame], radius: Float) async -> Result<MealVolume, FoodDepthFusion.Rejection> {
        FoodDepthFusion.evaluate(frames, radius: radius)
    }

    #if DEBUG
    /// Saves what the fusion received to Documents/FoodScans/<timestamp> for offline tuning.
    @concurrent static func dump(
        _ frames: [FoodScanFrame], radius: Float, result: Result<MealVolume, FoodDepthFusion.Rejection>?, jpeg: Data?
    ) async {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let stamp = Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
        let folder = documents.appending(path: "FoodScans").appending(path: stamp)
        try? FoodScanDump(frames: frames, radius: radius, result: result, jpeg: jpeg).write(to: folder)
    }
    #endif

    /// Why a scan gave no result, and what to do differently next time.
    static func hint(_ rejection: FoodDepthFusion.Rejection, frames: Int) -> String {
        switch rejection {
        case .frameContract: "Only \(frames) views were kept. Pan more slowly around the plate."
        case .coverage: "Not enough movement around the plate. Walk the phone further around it, about a quarter turn."
        case .alignment: "Couldn't line the views up with the table. Use a plain, flat table with space around the plate."
        case .floor: "Couldn't find the bare plate under the food. Leave a ring of plate showing around the food."
        case .unseen: "Part of the plate was never seen. Keep the whole plate in view while you pan."
        case .volume: "The views disagreed too much to give a range."
        case .cancelled: "The scan stopped."
        }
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
