import AZMath
import AZModel
import AZStore
import SwiftUI
import UIKit

/// One planned session this week: its day, its exercises, and a Start button that works on any day. A session done
/// early or late is logged today and ticks off the day it was planned for.
struct SessionView: View {
    let sessionID: UUID

    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    /// A logged set being changed.
    @State private var editing: SetEdit?
    /// The row swiped open, if any: one at a time across planned exercises, logs, logged exercises and logged sets.
    @State private var openRow: UUID?
    @State private var plannedRowHeights: [UUID: CGFloat] = [:]
    @State private var plannedDrag: PlannedDrag?
    @State private var reorderFailed = false
    /// Logged exercises open as bars, by workout and exercise (`groupKey`).
    @State private var openGroups: Set<String> = []
    /// Older logged workouts opened from their summary row, and how many workouts are listed.
    @State private var openWorkouts: Set<UUID> = []
    @State private var shownWorkouts = 5
    /// What was just deleted (a set, an exercise or a whole log), while Undo is offered.
    @State private var deleted: Deleted?
    @State private var undoTask: Task<Void, Never>?

    private struct Deleted {
        var title: String
        /// Exactly the sets that changed, so Undo never brings back one deleted earlier.
        var ids: [UUID]
    }

    private struct PlannedDrag {
        let source: Int
        let centers: [CGFloat]
        let slotHeight: CGFloat
        var distance: CGFloat = 0

        func destination(at distance: CGFloat) -> Int {
            let center = centers[source] + distance
            if distance < 0 {
                return centers.firstIndex { $0 >= center } ?? source
            }
            return centers.lastIndex { $0 <= center } ?? source
        }

        func shift(for index: Int) -> CGFloat {
            let target = destination(at: distance)
            if source < index, index <= target { return -slotHeight }
            if target <= index, index < source { return slotHeight }
            return 0
        }
    }

    private var canReorder: Bool { environment.live.sessionID != sessionID }

    var body: some View {
        let today = environment.today
        let session = (try? environment.store.weekSessions(today: today))?.first { $0.session.id == sessionID }
        let logged = (try? environment.store.loggedWorkouts(sessionID: sessionID)) ?? []
        VStack(spacing: 0) {
            TopBar {
                BackButton()
            } center: {
                EmptyView()
            } trailing: {
                Color.clear.frame(width: 44, height: 44)
            }
            if let session {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        SectionLabel(text: caption(session, today: today))
                        Text(session.session.name).font(.az(34, .heavy)).tracking(-0.85).padding(.top, 2)
                        if let note = note(session, today: today) {
                            Text(note).font(.az(14.5)).foregroundStyle(AZColor.muted).padding(.top, 6)
                        }
                        if !logged.isEmpty {
                            loggedLog(logged).padding(.top, 24)
                        }
                        SectionHeader(title: "Exercises").padding(.top, 24)
                        plannedExercises(session.lines).padding(.top, 4)
                    }
                    .padding(.horizontal, AZSpacing.gutter)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .onScrollPhaseChange { _, phase in
                    guard phase == .interacting, openRow != nil else { return }
                    withAnimation(.snappy(duration: 0.25)) { openRow = nil }
                }
                PrimaryButton(
                    title: session.done ? "Do It Again" : session.day == today ? "Start" : "Start It Now",
                    trailingImage: "play.fill", style: session.done ? .soft : .dark
                ) {
                    router.push(.workout(sessionID))
                }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.bottom, 12)
            } else {
                Text("This session isn't in your plan anymore.").font(.az(15)).foregroundStyle(AZColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, AZSpacing.gutter).padding(.top, 16)
                Spacer()
            }
        }
        .azScreen()
        .overlay(alignment: .bottom) {
            if let deleted { undoPill(deleted).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .sheet(item: $editing) { edit in
            EditSetSheet(edit: edit) { environment.changed() }
        }
        .alert("Couldn’t Reorder Exercises", isPresented: $reorderFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func plannedExercises(_ lines: [SessionPreview.Line]) -> some View {
        let ids = lines.map(\.id)
        let enabled = canReorder && ids.count > 1
        return VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                let lifted = plannedDrag?.source == index
                let shift = plannedDrag?.shift(for: index) ?? 0
                VStack(spacing: 0) {
                    plannedRow(line, index: index, ids: ids, enabled: enabled)
                    if index < ids.count - 1 {
                        Rectangle().fill(AZColor.hairline).frame(height: 1)
                    }
                }
                .scaleEffect(lifted ? 1.025 : 1)
                .shadow(color: AZColor.ink.opacity(lifted ? 0.18 : 0), radius: 7, y: 3)
                .animation(.snappy(duration: 0.25), value: lifted)
                .offset(y: shift)
                .animation(.snappy(duration: 0.25), value: shift)
                .offset(y: lifted ? plannedDrag?.distance ?? 0 : 0)
                .zIndex(lifted ? 1 : 0)
            }
        }
        .onChange(of: ids) { plannedDrag = nil }
        .onChange(of: enabled) { _, enabled in
            if !enabled { plannedDrag = nil }
        }
    }

    private func plannedRow(_ line: SessionPreview.Line, index: Int, ids: [UUID], enabled: Bool) -> some View {
        Button {
            guard plannedDrag == nil, !closeOpenRow() else { return }
            router.push(.exercise(line.exerciseID))
        } label: {
            row(line)
        }
        .buttonStyle(.plain)
        .gesture(
            RowHoldDrag(enabled: enabled) { event in
                handlePlannedDrag(event, index: index, ids: ids)
            }
        )
        .swipeActions(
            id: line.id, openID: $openRow,
            [
                SwipeAction(title: "Edit", systemImage: "pencil") { router.push(.exercise(line.exerciseID)) },
                SwipeAction(title: "Delete", systemImage: "trash", destructive: true) {
                    try? environment.store.removePlannedExercise(sessionID: sessionID, exerciseID: line.exerciseID)
                    environment.changed()
                },
            ]
        )
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            plannedRowHeights[line.id] = $0
        }
        .accessibilityActions {
            if enabled, index > 0 {
                Button("Move Up") { savePlannedOrder(ids, from: index, to: index - 1) }
            }
            if enabled, index < ids.count - 1 {
                Button("Move Down") { savePlannedOrder(ids, from: index, to: index + 1) }
            }
        }
    }

    private func handlePlannedDrag(_ event: RowHoldDrag.Event, index: Int, ids: [UUID]) {
        switch event {
        case .lifted:
            guard canReorder, plannedDrag == nil else { return }
            let heights = ids.compactMap { plannedRowHeights[$0] }
            guard heights.count == ids.count, heights.allSatisfy({ $0 > 0 }) else { return }
            var top: CGFloat = 0
            let centers = heights.map { height in
                let center = top + height / 2
                top += height + 1  // The hairline between rows.
                return center
            }
            _ = closeOpenRow()
            plannedDrag = PlannedDrag(source: index, centers: centers, slotHeight: heights[index] + 1)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .moved(let distance):
            guard plannedDrag?.source == index else { return }
            plannedDrag?.distance = distance
        case .dropped(let distance):
            guard let drag = plannedDrag, drag.source == index else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.snappy(duration: 0.25)) {
                plannedDrag = nil
                savePlannedOrder(ids, from: index, to: drag.destination(at: distance))
            }
        case .cancelled:
            guard plannedDrag?.source == index else { return }
            withAnimation(.snappy(duration: 0.25)) { plannedDrag = nil }
        }
    }

    private func savePlannedOrder(_ ids: [UUID], from source: Int, to target: Int) {
        guard canReorder, source != target else { return }
        var ordered = ids
        let moved = ordered.remove(at: source)
        ordered.insert(moved, at: target)
        do {
            try environment.store.reorderPlannedExercises(sessionID: sessionID, orderedIDs: ordered)
            withAnimation(.snappy(duration: 0.25)) { environment.changed() }
        } catch {
            reorderFailed = true
        }
    }

    /// Every workout logged for this session, newest first. The latest is open; older ones are a summary row that opens on
    /// tap, and "Show Older" reveals more. A workout whose sets were all deleted isn't here.
    private func loggedLog(_ entries: [(workout: Workout, sets: [LoggedSet])]) -> some View {
        let shown = Array(entries.prefix(shownWorkouts))
        return VStack(alignment: .leading, spacing: 24) {
            ForEach(Array(shown.enumerated()), id: \.element.workout.id) { index, entry in
                let sameDay = entries.filter { $0.workout.day == entry.workout.day }.count > 1
                if index == 0 || openWorkouts.contains(entry.workout.id) {
                    loggedSets(entry.workout, entry.sets, withTime: sameDay, collapsible: index > 0)
                } else {
                    olderRow(entry.workout, entry.sets, withTime: sameDay)
                }
            }
            if entries.count > shown.count {
                Button {
                    withAnimation(.snappy(duration: 0.3)) { shownWorkouts += 5 }
                } label: {
                    Text("Show Older").font(.az(15, .semibold)).foregroundStyle(AZColor.muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func logTitle(_ workout: Workout, withTime: Bool) -> String {
        let day = AppEnvironment.caption(workout.day)
        return withTime ? "\(day) · \(workout.startedAt.formatted(date: .omitted, time: .shortened))" : day
    }

    /// "52 Min", or "In Progress" while the workout is open.
    private func lengthNote(_ workout: Workout) -> String {
        WorkoutLength.label(workout) ?? "In Progress"
    }

    /// A collapsed older workout: its day, sets, best lift and length.
    private func olderRow(_ workout: Workout, _ sets: [LoggedSet], withTime: Bool) -> some View {
        let best = LoggedSetSummary.bestSet(sets)
        return Button {
            if closeOpenRow() { return }
            withAnimation(.snappy(duration: 0.3)) { _ = openWorkouts.insert(workout.id) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(logTitle(workout, withTime: withTime)).font(.az(16, .semibold)).lineLimit(1)
                    Text(
                        "\(sets.count) \(sets.count == 1 ? "Set" : "Sets") · \(lengthNote(workout))"
                    ).font(.az(13)).foregroundStyle(AZColor.muted)
                }
                Spacer(minLength: 8)
                if let best {
                    Text("Best \(loadNumber(best.loadKg)) × \(best.reps)").font(.az(14, .bold)).monospacedDigit()
                }
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(AZColor.faint)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the sets")
        .swipeActions(id: workout.id, openID: $openRow, fullSwipe: false, logActions(workout, sets))
    }

    /// Edit opens the log with every exercise as bars; Delete takes out every set of it (Undo brings back those).
    /// No full swipe: it could wipe an hour of logging.
    private func logActions(_ workout: Workout, _ sets: [LoggedSet]) -> [SwipeAction] {
        [
            SwipeAction(title: "Edit", systemImage: "pencil") {
                withAnimation(.snappy(duration: 0.3)) {
                    openWorkouts.insert(workout.id)
                    openGroups.formUnion(sets.map { groupKey(workout, $0.exerciseID) })
                }
            },
            SwipeAction(title: "Delete", systemImage: "trash", destructive: true) {
                discard(title: "Workout") { try $0.discardSets(in: workout.id) }
            },
        ]
    }

    private func groupKey(_ workout: Workout, _ exerciseID: String) -> String { "\(workout.id.uuidString)|\(exerciseID)" }

    /// Closes a swiped-open row instead of acting on a tap. True when one was open.
    private func closeOpenRow() -> Bool {
        guard openRow != nil else { return false }
        withAnimation(.snappy(duration: 0.25)) { openRow = nil }
        return true
    }

    /// A logged exercise's swipe id: its first set's id with one byte changed, so it never matches a set bar's.
    private func groupID(_ group: LoggedSetSummary) -> UUID {
        guard let first = group.sets.first?.id else { return UUID() }
        var bytes = first.uuid
        bytes.15 ^= 0xFF
        return UUID(uuid: bytes)
    }

    /// What was lifted in one workout, one block per exercise. Tap a block to open its sets as bars, swipe a set to
    /// edit or delete it.
    private func loggedSets(_ workout: Workout, _ sets: [LoggedSet], withTime: Bool, collapsible: Bool) -> some View {
        let previous = (try? environment.store.previousSets(exerciseIDs: Array(Set(sets.map(\.exerciseID))), before: workout.day)) ?? [:]
        let groups = LoggedSetSummary.group(sets, previous: previous)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if closeOpenRow() { return }
                if collapsible { withAnimation(.snappy(duration: 0.3)) { _ = openWorkouts.remove(workout.id) } }
            } label: {
                SectionHeader(title: "Logged \(logTitle(workout, withTime: withTime))", note: lengthNote(workout))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .swipeActions(id: workout.id, openID: $openRow, fullSwipe: false, logActions(workout, sets))
            Text("Swipe to Edit · Darker = Fewer Reps Left").font(.az(12.5)).foregroundStyle(AZColor.muted).padding(.top, 2)
            HairlineStack {
                ForEach(groups) { group in loggedGroup(group, in: workout) }
            }
            .padding(.top, 4)
        }
        .transition(.opacity)
    }

    private func loggedGroup(_ group: LoggedSetSummary, in workout: Workout) -> some View {
        let name = Library.standard.exercise(group.exerciseID)?.name ?? group.exerciseID
        let key = groupKey(workout, group.exerciseID)
        let open = openGroups.contains(key)
        return VStack(alignment: .leading, spacing: 10) {
            // The block's header (and its chips while closed) swipes as a block. Open, only the header does, and each
            // bar keeps its own swipe.
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    if closeOpenRow() { return }
                    withAnimation(.snappy(duration: 0.3)) {
                        if open { openGroups.remove(key) } else { openGroups.insert(key) }
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(name).font(.az(16, .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("Best \(loadNumber(group.best.loadKg)) × \(group.best.reps)").font(.az(14, .bold))
                            if let change = group.changeKg { Text(changeText(change)).font(.az(13)).foregroundStyle(AZColor.muted) }
                        }
                        .monospacedDigit()
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(AZColor.faint)
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                .accessibilityHint(open ? "Hides the sets" : "Shows the sets")
                if !open {
                    ChipFlow(spacing: 6) {
                        ForEach(group.sets) { set in
                            Text("\(loadNumber(set.loadKg)) × \(set.reps)")
                                .font(.az(13.5, .semibold)).monospacedDigit()
                                .foregroundStyle(effortInk(set.rir))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(effortFill(set.rir), in: .rect(cornerRadius: 9, style: .continuous))
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(setLabel(set, number: (group.sets.firstIndex(of: set) ?? 0) + 1))
                        }
                    }
                    .transition(.opacity)
                }
            }
            .swipeActions(
                id: groupID(group), openID: $openRow,
                [
                    SwipeAction(title: "Edit", systemImage: "pencil") {
                        // One set goes straight to its editor; more open as bars, each ready to edit.
                        if group.sets.count == 1, let only = group.sets.first {
                            editing = SetEdit(set: only, number: 1, exercise: name)
                        } else {
                            withAnimation(.snappy(duration: 0.3)) { _ = openGroups.insert(key) }
                        }
                    },
                    SwipeAction(title: "Delete", systemImage: "trash", destructive: true) {
                        discard(title: name) { try $0.discardSets(in: workout.id, exerciseID: group.exerciseID) }
                    },
                ]
            )
            if open {
                VStack(spacing: 6) {
                    ForEach(Array(group.sets.enumerated()), id: \.element.id) { index, set in
                        setBar(group, set, number: index + 1, name: name)
                            .transition(.opacity)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func setBar(_ group: LoggedSetSummary, _ set: LoggedSet, number: Int, name: String) -> some View {
        HStack(spacing: 10) {
            Text("\(number)").font(.az(13, .semibold)).foregroundStyle(AZColor.muted).monospacedDigit()
                .frame(width: 14, alignment: .leading)
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(effortFill(set.rir))
                    .frame(width: geo.size.width * group.barFraction(set))
            }
            .frame(height: 18)
            Text("\(loadNumber(set.loadKg)) × \(set.reps)").font(.az(14, .bold)).monospacedDigit()
            Text(set.rir.map { "\(LoggedSetSummary.effort(rir: $0) ?? 0)\($0 >= 4 ? "+" : "") Left" } ?? "")
                .font(.az(13)).foregroundStyle(AZColor.muted).monospacedDigit()
                .frame(width: 52, alignment: .trailing)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .onTapGesture { _ = closeOpenRow() }
        .swipeActions(
            id: set.id, openID: $openRow,
            [
                SwipeAction(title: "Edit", systemImage: "pencil") {
                    editing = SetEdit(set: set, number: number, exercise: name)
                },
                SwipeAction(title: "Delete", systemImage: "trash", destructive: true) {
                    discard(title: "Set") {
                        try $0.discardSet(set.id)
                        return [set.id]
                    }
                },
            ]
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(setLabel(set, number: number))
    }

    /// Deletes sets as a status (one transaction; the rows stay) and offers Undo for a few seconds. "Lat Pulldown Deleted".
    private func discard(title: String, _ delete: (AZStore) throws -> [UUID]) {
        guard let ids = try? delete(environment.store), !ids.isEmpty else { return }
        withAnimation(.snappy(duration: 0.3)) { environment.changed() }
        withAnimation(.snappy(duration: 0.25)) { deleted = Deleted(title: title, ids: ids) }
        undoTask?.cancel()
        undoTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.25)) { deleted = nil }
        }
    }

    private func undoDiscard() {
        guard let deleted else { return }
        undoTask?.cancel()
        try? environment.store.restoreSets(deleted.ids)
        withAnimation(.snappy(duration: 0.3)) {
            self.deleted = nil
            environment.changed()
        }
    }

    /// "Lat Pulldown Deleted · Undo", at the bottom of the screen.
    private func undoPill(_ deleted: Deleted) -> some View {
        HStack(spacing: 14) {
            Text("\(deleted.title) Deleted").font(.az(14.5, .semibold)).lineLimit(1)
            Button(action: undoDiscard) {
                Text("Undo").font(.az(14.5, .bold)).underline()
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(AZColor.buttonInk)
        .padding(.horizontal, 18)
        .background(AZColor.button, in: .rect(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, AZSpacing.gutter)
        .padding(.bottom, 84)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Undo", undoDiscard)
    }

    private func setLabel(_ set: LoggedSet, number: Int) -> String {
        let left = set.rir.map { ", \(LoggedSetSummary.effort(rir: $0) ?? 0) reps left" } ?? ""
        return "Set \(number), \(environment.units.load(set.loadKg)) by \(set.reps)\(left)"
    }

    /// The load without its unit, for chips and bars: "155".
    private func loadNumber(_ kg: Double) -> String {
        environment.units.load(kg).split(separator: " ").first.map(String.init) ?? ""
    }

    private func changeText(_ kg: Double) -> String {
        let text = environment.units.load(abs(kg))
        if text.hasPrefix("0 ") { return "Same as Last Time" }
        return "\(kg > 0 ? "+" : "-")\(text)"
    }

    /// Accent from strong (no reps left) to faint (four or more). No RIR is a neutral fill.
    private func effortFill(_ rir: Double?) -> Color {
        guard let level = LoggedSetSummary.effort(rir: rir) else { return AZColor.fill }
        return AZColor.accent.opacity([1, 0.78, 0.55, 0.36, 0.2][level])
    }

    private func effortInk(_ rir: Double?) -> Color {
        guard let level = LoggedSetSummary.effort(rir: rir) else { return AZColor.ink }
        return level <= 1 ? .white : AZColor.ink
    }

    /// "Today · 45 min", "Friday, Nov 27 · 45 min", "Done This Week"
    private func caption(_ session: SessionPreview, today: String) -> String {
        if session.done { return "Done This Week" }
        let day = session.day == today ? "Today" : AppEnvironment.caption(session.day)
        return "\(day) · \(session.minutes) min"
    }

    private func note(_ session: SessionPreview, today: String) -> String? {
        if session.done { return nil }
        let weekday = Day.date(session.day)?.formatted(.dateTime.weekday(.wide)) ?? "its day"
        if session.day > today { return "Starting it now logs it for today and ticks off \(weekday)." }
        if session.day < today { return "Planned for \(weekday). You can still do it today." }
        if session.moved { return "Div moved this here from \(session.session.weekdayName) for this week." }
        return nil
    }

    private func row(_ line: SessionPreview.Line) -> some View {
        HStack(spacing: 8) {
            Text(line.name).font(.az(16, .semibold)).lineLimit(1)
            if let was = line.swappedFrom {
                DivMark(size: 16)
                WasValue(value: was).font(.az(13.5)).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(line.prescription).font(.az(15))
                if let kg = line.loadKg {
                    Text(environment.units.load(kg)).font(.az(14))
                }
            }
            .foregroundStyle(AZColor.muted)
            .monospacedDigit()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(AZColor.faint)
        }
        .frame(minHeight: 56)
        .contentShape(.rect)
    }
}

/// Chips side by side, wrapping to a new line when the row is full.
private struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let spots = arrange(width: bounds.width, subviews).origins
        for (subview, origin) in zip(subviews, spots) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: widest, height: y + rowHeight), origins)
    }
}

#Preview {
    NavigationStack { SessionView(sessionID: UUID()) }.environment(Router()).environment(AppEnvironment.preview())
}
