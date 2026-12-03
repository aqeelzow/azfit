import AZMath
import AZModel
import AZStore
import SwiftUI

/// One planned session this week: its day, its exercises, and a Start button that works on any day. A session done
/// early or late is logged today and ticks off the day it was planned for.
struct SessionView: View {
    let sessionID: UUID

    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    /// A logged set being changed.
    @State private var editing: SetEdit?
    /// The exercise row swiped open, if any.
    @State private var openLine: UUID?
    /// Exercises whose logged sets are open as bars.
    @State private var openGroups: Set<String> = []
    /// The logged set swiped open, if any.
    @State private var openSet: UUID?
    /// Older logged workouts opened from their summary row, and how many workouts are listed.
    @State private var openWorkouts: Set<UUID> = []
    @State private var shownWorkouts = 5
    /// The set just deleted, while Undo is offered.
    @State private var undoSet: UUID?
    @State private var undoTask: Task<Void, Never>?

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
                        HairlineStack {
                            ForEach(session.lines) { line in
                                Button {
                                    if openLine != nil {
                                        withAnimation(.snappy(duration: 0.25)) { openLine = nil }
                                    } else {
                                        router.push(.exercise(line.exerciseID))
                                    }
                                } label: {
                                    row(line)
                                }
                                .buttonStyle(.plain)
                                .swipeToDelete(id: line.id, openID: $openLine) {
                                    try? environment.store.removePlannedExercise(sessionID: sessionID, exerciseID: line.exerciseID)
                                    environment.changed()
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(.horizontal, AZSpacing.gutter)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .onScrollPhaseChange { _, phase in
                    guard phase == .interacting, openLine != nil || openSet != nil else { return }
                    withAnimation(.snappy(duration: 0.25)) {
                        openLine = nil
                        openSet = nil
                    }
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
            if undoSet != nil { undoPill.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .sheet(item: $editing) { edit in
            EditSetSheet(edit: edit) { environment.changed() }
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
    }

    /// What was lifted in one workout, one block per exercise. Tap a block to open its sets as bars, swipe a set to
    /// edit or delete it.
    private func loggedSets(_ workout: Workout, _ sets: [LoggedSet], withTime: Bool, collapsible: Bool) -> some View {
        let previous = (try? environment.store.previousSets(exerciseIDs: Array(Set(sets.map(\.exerciseID))), before: workout.day)) ?? [:]
        let groups = LoggedSetSummary.group(sets, previous: previous)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if collapsible { withAnimation(.snappy(duration: 0.3)) { _ = openWorkouts.remove(workout.id) } }
            } label: {
                SectionHeader(title: "Logged \(logTitle(workout, withTime: withTime))", note: lengthNote(workout))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!collapsible)
            Text("Swipe to Edit · Darker = Fewer Reps Left").font(.az(12.5)).foregroundStyle(AZColor.muted).padding(.top, 2)
            HairlineStack {
                ForEach(groups) { group in loggedGroup(group) }
            }
            .padding(.top, 4)
        }
        .transition(.opacity)
    }

    private func loggedGroup(_ group: LoggedSetSummary) -> some View {
        let name = Library.standard.exercise(group.exerciseID)?.name ?? group.exerciseID
        let open = openGroups.contains(group.exerciseID)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.3)) {
                    if open { openGroups.remove(group.exerciseID) } else { openGroups.insert(group.exerciseID) }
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
            if open {
                VStack(spacing: 6) {
                    ForEach(Array(group.sets.enumerated()), id: \.element.id) { index, set in
                        setBar(group, set, number: index + 1, name: name)
                            .transition(.opacity)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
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
        .onTapGesture { if openSet != nil { withAnimation(.snappy(duration: 0.25)) { openSet = nil } } }
        .swipeActions(
            id: set.id, openID: $openSet,
            [
                SwipeAction(title: "Edit", systemImage: "pencil") {
                    editing = SetEdit(set: set, number: number, exercise: name)
                },
                SwipeAction(title: "Delete", systemImage: "trash", destructive: true) { discard(set) },
            ]
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(setLabel(set, number: number))
    }

    /// Deletes a set as a status and offers Undo for a few seconds.
    private func discard(_ set: LoggedSet) {
        try? environment.store.discardSet(set.id)
        withAnimation(.snappy(duration: 0.3)) { environment.changed() }
        withAnimation(.snappy(duration: 0.25)) { undoSet = set.id }
        undoTask?.cancel()
        undoTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.25)) { undoSet = nil }
        }
    }

    private func undoDiscard() {
        guard let id = undoSet else { return }
        undoTask?.cancel()
        try? environment.store.restoreSet(id)
        withAnimation(.snappy(duration: 0.3)) {
            undoSet = nil
            environment.changed()
        }
    }

    /// "Set Deleted · Undo", at the bottom of the screen.
    private var undoPill: some View {
        HStack(spacing: 14) {
            Text("Set Deleted").font(.az(14.5, .semibold))
            Button(action: undoDiscard) {
                Text("Undo").font(.az(14.5, .bold)).underline()
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(AZColor.buttonInk)
        .padding(.horizontal, 18)
        .background(AZColor.ink, in: .rect(cornerRadius: 14, style: .continuous))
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
