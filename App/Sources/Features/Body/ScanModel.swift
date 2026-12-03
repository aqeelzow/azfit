import AZMath
import AZModel
import Observation
import SwiftUI

/// A scan's frames in memory, small enough for two scans at once.
@MainActor
@Observable
final class ScanPictures {
    private(set) var images: [CGImage] = []
    private(set) var angles: [Double] = []
    private(set) var failed = false
    @ObservationIgnored private var loaded: UUID?

    /// `maxPixels` is the longer side. Frames that can't be read are left out, and none at all is a failure.
    func load(_ scan: BodyScan, maxPixels: Int = 900) async {
        guard loaded != scan.id else { return }
        loaded = scan.id
        images = []
        angles = []
        failed = false
        let frames = await Task.detached(priority: .userInitiated) {
            scan.frames.compactMap { frame in
                ScanFiles.image(frame, of: scan.id, maxPixels: maxPixels).map { (image: $0, angle: frame.angle) }
            }
        }.value
        guard loaded == scan.id else { return }
        images = frames.map(\.image)
        angles = frames.map(\.angle)
        failed = frames.isEmpty
        if failed { loaded = nil }
    }
}

/// The body at an angle: the cut-out frame nearest to it. Animating the angle turns the body through the frames.
struct ScanFigure: View, Animatable {
    var pictures: ScanPictures
    var angle: Double

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        ZStack {
            if let index = ScanFrames.nearest(to: angle, in: pictures.angles) {
                Image(decorative: pictures.images[index], scale: 1).resizable().interpolation(.high).scaledToFit()
            } else if pictures.failed {
                Text("Couldn't open this scan").font(.az(14, .semibold)).foregroundStyle(AZColor.muted)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Dragging across turns the body, and VoiceOver steps it a quarter turn at a time.
struct ScanTurning: ViewModifier {
    /// Degrees, not wrapped, so a turn past the front animates the short way.
    @Binding var angle: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Double?

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .gesture(
                SidewaysPan { across in
                    if start == nil { start = angle }
                    angle = (start ?? angle) - across * 0.8
                } onEnd: { speed in
                    start = nil
                    guard !reduceMotion else { return }
                    withAnimation(.easeOut(duration: 0.6)) { angle -= min(max(speed * 0.12, -150), 150) }
                }
            )
            .accessibilityElement()
            .accessibilityLabel("Body Model")
            .accessibilityValue(TurnTracker.side(at: angle).name)
            .accessibilityAdjustableAction { direction in angle += direction == .increment ? 90 : -90 }
    }
}

/// A drag that only starts sideways, so dragging up or down over the body still scrolls the page (SwiftUI's own drag
/// gesture stops it).
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// Points across since the drag began.
    var onMove: (Double) -> Void
    /// Points a second when let go.
    var onEnd: (Double) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: onMove(pan.translation(in: pan.view).x)
        case .ended: onEnd(pan.velocity(in: pan.view).x)
        case .cancelled, .failed: onEnd(0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }
}

/// Front, left, back, right: turns the body to that side the short way round.
struct ScanSidePicker: View {
    @Binding var angle: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ScanSide.allCases, id: \.self) { side in
                Chip(title: side.name, isOn: TurnTracker.side(at: angle) == side) {
                    let ahead = TurnTracker.wrap(side.angle - angle)
                    let target = angle + (ahead > 180 ? ahead - 360 : ahead)
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5)) { angle = target }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

extension BodyScan {
    /// "Nov 21"
    var day: String { takenAt.formatted(.dateTime.month(.abbreviated).day()) }
    var time: String { takenAt.formatted(date: .omitted, time: .shortened) }
}

extension BodyScan.Conditions {
    var lightName: String {
        switch light {
        case .dim: "Dim"
        case .indoor: "Indoor"
        case .bright: "Bright"
        case nil: "Not measured"
        }
    }

    var cameraName: String { camera == .front ? "Front" : "Back" }
}

/// What makes a comparison fair. On every scan page.
struct ScanReminder: View {
    var body: some View {
        Text("Same spot, same light, same time of day, best first thing in the morning. That matters more than anything else.")
            .font(.az(14)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
    }
}
