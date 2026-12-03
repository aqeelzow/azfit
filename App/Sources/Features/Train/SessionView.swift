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

    var body: some View {
        let today = environment.today
        let session = (try? environment.store.weekSessions(today: today))?.first { $0.session.id == sessionID }
        let logged = try? environment.store.loggedWorkout(sessionID: sessionID, today: today)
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
                        if let logged {
                            loggedSets(logged.workout, logged.sets).padding(.top, 24)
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
                    if phase == .interacting, openLine != nil { withAnimation(.snappy(duration: 0.25)) { openLine = nil } }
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
        .sheet(item: $editing) { edit in
            EditSetSheet(edit: edit) { environment.changed() }
        }
    }

    /// What was lifted in this week's workout of this session. Tap a set to change it.
    private func loggedSets(_ workout: Workout, _ sets: [LoggedSet]) -> some View {
        var counts: [String: Int] = [:]
        let rows = sets.map { set in
            counts[set.exerciseID, default: 0] += 1
            return SetEdit(
                set: set, number: counts[set.exerciseID] ?? 1,
                exercise: Library.standard.exercise(set.exerciseID)?.name ?? set.exerciseID)
        }
        return VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Logged \(AppEnvironment.caption(workout.day))", note: "Tap to Change")
            HairlineStack {
                ForEach(rows) { row in
                    Button {
                        editing = row
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.exercise).font(.az(16, .semibold)).lineLimit(1)
                                Text("Set \(row.number)").font(.az(13)).foregroundStyle(AZColor.muted)
                            }
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("\(environment.units.load(row.set.loadKg)) × \(row.set.reps)").font(.az(15, .bold))
                                if let rir = row.set.rir {
                                    Text("\(rir >= 4 ? "4+" : "\(Int(rir))") left").font(.az(13)).foregroundStyle(AZColor.muted)
                                }
                            }
                            .monospacedDigit()
                            Image(systemName: "pencil").font(.system(size: 13, weight: .semibold)).foregroundStyle(AZColor.faint)
                        }
                        .frame(minHeight: 56)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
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

#Preview {
    NavigationStack { SessionView(sessionID: UUID()) }.environment(Router()).environment(AppEnvironment.preview())
}
