import SwiftUI

/// The big bottom button: "Continue", "Log 640 kcal", "Done". Near-black in light mode.
struct PrimaryButton: View {
    enum Style { case dark, soft, accent }
    var title: String
    var trailingImage: String?
    var style: Style = .dark
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                if let trailingImage { Image(systemName: trailingImage).font(.system(size: 16, weight: .semibold)) }
            }
            .font(.az(16.5, .bold))
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .foregroundStyle(foreground)
            .background(background, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    private var foreground: Color {
        switch style {
        case .dark: AZColor.buttonInk
        case .soft: AZColor.ink
        case .accent: .white
        }
    }

    private var background: Color {
        switch style {
        case .dark: AZColor.button
        case .soft: AZColor.fill
        case .accent: AZColor.accent
        }
    }
}

/// The small pill used inside notes and rows: "Undo", "Keep 8 reps", "Add it".
struct PillButton: View {
    enum Style {
        /// Near-black, the main answer ("Add it").
        case dark
        /// White card, on lavender ("Undo").
        case card
        /// Neutral fill, on white ("Swap", "See the math").
        case fill
        /// Purple ("Finish").
        case accent
    }

    var title: String
    var systemImage: String?
    var trailingImage: String?
    var style: Style = .card
    var height: CGFloat = 34
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 13, weight: .bold)) }
                Text(title).lineLimit(1)
                if let trailingImage { Image(systemName: trailingImage).font(.system(size: 12, weight: .bold)) }
            }
            .font(.az(14, .bold))
            .padding(.horizontal, 14)
            .frame(height: height)
            .foregroundStyle(foreground)
            .background(background, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var foreground: Color {
        switch style {
        case .dark: AZColor.buttonInk
        case .card, .fill: AZColor.ink
        case .accent: .white
        }
    }

    private var background: Color {
        switch style {
        case .dark: AZColor.button
        case .card: AZColor.card
        case .fill: AZColor.fill
        case .accent: AZColor.accent
        }
    }
}

/// The 44 pt square button in the top corners: back, search, share.
struct IconButton: View {
    var systemImage: String
    var label: String
    var size: CGFloat = 44
    var background: Color = AZColor.fill
    var foreground: Color = AZColor.ink
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .frame(width: size, height: size)
                .foregroundStyle(foreground)
                .background(background, in: .rect(cornerRadius: size * 0.32, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A filter chip: "Shoulders", "3M". The selected one is near-black.
struct Chip: View {
    var title: String
    var isOn = false
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.az(14, .semibold))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .foregroundStyle(isOn ? AZColor.buttonInk : AZColor.ink)
                .background(isOn ? AZColor.button : AZColor.fill, in: .capsule)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// The row of controls at the top of a pushed screen: a button on each side and a centered title.
struct TopBar<Leading: View, Center: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var center: Center
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ZStack {
            center
            HStack {
                leading
                Spacer()
                trailing
            }
        }
        .frame(height: 44)
        .padding(.horizontal, AZSpacing.gutter)
        .padding(.top, 6)
    }
}

extension TopBar where Center == TopBarTitle {
    init(title: String, subtitle: String? = nil, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.init(leading: leading, center: { TopBarTitle(title: title, subtitle: subtitle) }, trailing: trailing)
    }
}

struct TopBarTitle: View {
    var title: String
    var subtitle: String?

    var body: some View {
        VStack(spacing: 1) {
            Text(title).font(.az(17, .heavy))
            if let subtitle { Text(subtitle).font(.az(13, .medium)).foregroundStyle(AZColor.muted) }
        }
    }
}

/// The back button every pushed screen uses.
struct BackButton: View {
    @Environment(\.dismiss) private var dismiss
    var systemImage = "chevron.left"

    var body: some View {
        IconButton(systemImage: systemImage, label: "Back") { dismiss() }
    }
}

/// Small grey label above a section: "Needs you", "Up next".
struct SectionLabel: View {
    var text: String
    var body: some View {
        Text(text).font(.az(14, .semibold)).foregroundStyle(AZColor.muted)
    }
}

/// A section heading with an optional quiet note on the right: "New record ... History".
struct SectionHeader: View {
    var title: String
    var note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.az(19, .heavy))
            Spacer()
            if let note { Text(note).font(.az(14, .semibold)).foregroundStyle(AZColor.muted) }
        }
    }
}

/// A screen title with the small date line above it: "Saturday, Nov 21 / Eat".
struct LargeTitle: View {
    var caption: String
    var title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionLabel(text: caption)
            Text(title).font(.az(34, .heavy)).tracking(-0.85)
        }
    }
}

/// A thin horizontal meter. Protein is a bar, never a ring (D-013).
struct MeterBar: View {
    var value: Double
    var color: Color = AZColor.accent
    var track: Color = AZColor.track
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(color).frame(width: geo.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: height)
    }
}

/// A list of rows with a hairline between each, like the design's `.li + .li`.
struct HairlineStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Rectangle().fill(AZColor.hairline).frame(height: 1) }
                    row
                }
            }
        }
    }
}

/// One button behind a swiped row.
struct SwipeAction {
    var title: String
    var systemImage: String
    /// Destructive actions are red, and the last one runs on a full swipe.
    var destructive = false
    var action: () -> Void
}

/// Swipe a row left to reveal rounded action buttons, like the iOS list. A full swipe runs the last action when it is
/// destructive (unless `fullSwipe` is off). `openID` is shared by the rows of a list so only one is open at a time; set it
/// to nil to close them all.
///
/// The buttons live in the row's background, so they never change its layout, and every offset and width is capped at the
/// row's own width. The row may slide out over the page gutter (the clip is wider than the row, not the layout). The drag is
/// a `UIPanGestureRecognizer` that only begins for a mostly horizontal drag to the left (or any horizontal drag while open),
/// and makes the enclosing scroll views wait for it, so a swipe on a row doesn't also page the day or scroll the page.
private struct SwipeActions: ViewModifier {
    let id: UUID
    @Binding var openID: UUID?
    let actions: [SwipeAction]
    let fullSwipe: Bool

    @State private var drag: CGFloat = 0
    @State private var size: CGSize = .zero
    /// Set while a destructive action runs: the row slides out, then collapses, then the action removes it.
    @State private var leaving = false
    @State private var pinnedHeight: CGFloat?
    private let buttonWidth: CGFloat = 68
    private let gap: CGFloat = 6

    private var width: CGFloat { max(size.width, 0) }
    private var reveal: CGFloat { min(CGFloat(actions.count) * (buttonWidth + gap) + gap, width) }
    private var isOpen: Bool { openID == id }
    private var fullSwipeDistance: CGFloat { reveal + 90 }
    private var fullSwipeDeletes: Bool { fullSwipe && actions.last?.destructive == true }
    /// How far the row is moved left, 0 to the row's width.
    private var shift: CGFloat {
        if leaving { return width }
        let raw = (isOpen ? reveal : 0) - drag
        return min(max(raw, 0), fullSwipeDeletes ? width : reveal)
    }

    func body(content: Content) -> some View {
        content
            .background(AZColor.background)
            .offset(x: -shift)
            .animation(.snappy(duration: 0.25), value: isOpen)
            .background(alignment: .trailing) { buttons }
            .mask { Rectangle().padding(.horizontal, -AZSpacing.gutter) }
            .frame(height: pinnedHeight)
            .opacity(pinnedHeight == 0 ? 0 : 1)
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                size = $0
            }
            #if os(iOS)
        .gesture(
            RowPan(
                isOpen: isOpen,
                onChange: { drag = $0 },
                onEnd: { translation, velocity in settle(translation, velocity) },
                onCancel: { withAnimation(.snappy(duration: 0.25)) { drag = 0 } })
        )
            #endif
            .allowsHitTesting(!leaving)
            .modifier(NamedActions(actions: actions))
    }

    private var buttons: some View {
        let shown = min(shift, width)
        return HStack(spacing: gap) {
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                let isLast = index == actions.count - 1
                Button {
                    run(action)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: action.systemImage).font(.system(size: 15, weight: .semibold))
                        Text(action.title).font(.az(12, .bold))
                    }
                    .lineLimit(1)
                    .foregroundStyle(action.destructive ? Color.white : AZColor.ink)
                    .frame(width: min(buttonWidth + (isLast ? max(shown - reveal, 0) : 0), width))
                    .frame(maxHeight: .infinity)
                    .background(
                        action.destructive ? Color.red : AZColor.fill, in: .rect(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 1)
        .padding(.trailing, gap)
        .frame(width: shown, alignment: .trailing)
        .clipped()
        .frame(maxWidth: .infinity, alignment: .trailing)
        .opacity(shown > 0 ? 1 : 0)
        .accessibilityHidden(true)
    }

    private func settle(_ translation: CGFloat, _ velocity: CGFloat) {
        // Opening counts a little of the fling. Deleting only counts how far the row was dragged, so a quick flick opens
        // the actions and never deletes.
        let dragged = (isOpen ? reveal : 0) - translation
        let total = dragged - velocity * 0.12
        withAnimation(.snappy(duration: 0.25)) {
            if fullSwipeDeletes, dragged > fullSwipeDistance, let last = actions.last {
                drag = 0
                run(last)
            } else {
                openID = total > reveal / 2 ? id : nil
                drag = 0
            }
        }
    }

    private func run(_ action: SwipeAction) {
        guard action.destructive else {
            withAnimation(.snappy(duration: 0.25)) {
                openID = nil
                drag = 0
            }
            action.action()
            return
        }
        pinnedHeight = size.height
        withAnimation(.easeOut(duration: 0.2)) {
            leaving = true
            openID = nil
            drag = 0
        }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.easeInOut(duration: 0.22)) { pinnedHeight = 0 }
            try? await Task.sleep(for: .milliseconds(220))
            action.action()
            // If the action left the row in place, it comes back closed.
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.snappy(duration: 0.25)) {
                leaving = false
                pinnedHeight = nil
            }
        }
    }
}

#if os(iOS)
private final class RowSwipePan: UIPanGestureRecognizer {}

/// The row's horizontal drag, as a pan recognizer so it can decide whether to begin and make scroll views wait for it.
private struct RowPan: UIGestureRecognizerRepresentable {
    var isOpen: Bool
    var onChange: (CGFloat) -> Void
    var onEnd: (CGFloat, CGFloat) -> Void
    var onCancel: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = RowSwipePan()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isOpen = isOpen
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let x = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed: onChange(x)
        case .ended: onEnd(x, recognizer.velocity(in: recognizer.view).x)
        case .cancelled, .failed: onCancel()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isOpen = false

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            let translation = pan.translation(in: pan.view)
            // Mostly horizontal, by where the finger has gone and where it is headed.
            guard abs(velocity.x) > abs(velocity.y) * 1.5, abs(translation.x) >= abs(translation.y) else { return false }
            return isOpen || velocity.x < 0
        }

        /// Scroll views around the row (the day pager, the page) wait for the row's drag to fail before they begin.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer,
                let row = gestureRecognizer.view, row.isDescendant(of: scroll)
            else { return false }
            return true
        }
    }
}

/// A stationary hold lifts the row, then the same recognizer tracks the finger until it drops.
struct RowHoldDrag: UIGestureRecognizerRepresentable {
    enum Event {
        case lifted
        case moved(CGFloat)
        case dropped(CGFloat)
        case cancelled
    }

    var enabled: Bool
    var onEvent: (Event) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.delegate = context.coordinator
        hold.minimumPressDuration = 0.4
        hold.allowableMovement = 8
        hold.isEnabled = enabled
        return hold
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        // Window coordinates stay fixed while the row moves under the finger.
        let y = recognizer.location(in: recognizer.view?.window).y
        let distance = y - context.coordinator.startY
        switch recognizer.state {
        case .began:
            context.coordinator.startY = y
            onEvent(.lifted)
        case .changed: onEvent(.moved(distance))
        case .ended: onEvent(.dropped(distance))
        case .cancelled: onEvent(.cancelled)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var startY: CGFloat = 0

        /// Moving before the hold fails it, letting the horizontal swipe or vertical scroll begin normally.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            if other is RowSwipePan { return true }
            guard let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer,
                let row = gestureRecognizer.view, row.isDescendant(of: scroll)
            else { return false }
            return true
        }
    }
}
#endif

/// VoiceOver actions for each swipe action.
private struct NamedActions: ViewModifier {
    let actions: [SwipeAction]

    func body(content: Content) -> some View {
        actions.reduce(AnyView(content)) { view, action in
            AnyView(view.accessibilityAction(named: action.title) { action.action() })
        }
    }
}

extension View {
    /// Swipe-left actions for a row that isn't in a `List`. See `SwipeActions`.
    /// `fullSwipe` off keeps a long swipe from running the last action (for things that hold a lot of logging).
    func swipeActions(id: UUID, openID: Binding<UUID?>, fullSwipe: Bool = true, _ actions: [SwipeAction]) -> some View {
        modifier(SwipeActions(id: id, openID: openID, actions: actions, fullSwipe: fullSwipe))
    }

    /// Swipe-to-delete for a row that isn't in a `List`: one rounded red Delete.
    func swipeToDelete(id: UUID, openID: Binding<UUID?>, onDelete: @escaping () -> Void) -> some View {
        swipeActions(id: id, openID: openID, [SwipeAction(title: "Delete", systemImage: "trash", destructive: true, action: onDelete)])
    }
}

/// A photo from the asset catalog, cropped to a rounded square. Never a circle (D-013).
struct PhotoTile: View {
    var name: String
    var size: CGFloat = 48
    var radius: CGFloat = 14

    var body: some View {
        Image(name)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A square icon on a tinted rounded square: the leading icon in Div's log, the record row, quick add.
struct IconTile: View {
    var systemImage: String
    var size: CGFloat = 44
    var foreground: Color = AZColor.divInk
    var background: Color = AZColor.divTint

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.42, weight: .semibold))
            .frame(width: size, height: size)
            .foregroundStyle(foreground)
            .background(background, in: .rect(cornerRadius: size * 0.32, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The rounded switch from "What Div knows". A rounded square knob, not a circle (D-013).
struct SquareToggle: View {
    @Binding var isOn: Bool
    var label: String

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) { isOn.toggle() }
        } label: {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.white)
                .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                .frame(width: 24, height: 24)
                .frame(maxWidth: .infinity, alignment: isOn ? .trailing : .leading)
                .padding(3)
                .frame(width: 50, height: 30)
                .background(isOn ? AZColor.accent : AZColor.track, in: .rect(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

extension View {
    /// Every prototype screen: the design background, full bleed, and no system navigation bar
    /// (each screen draws its own top bar from the design).
    func azScreen() -> some View {
        self
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(AZColor.background.ignoresSafeArea())
            #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
            #endif
    }
}
