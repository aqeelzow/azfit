import AZModel
import AZStore
import SwiftUI

/// The live session: a planned session's exercises one at a time. Each set is logged as lifted, with last time's numbers
/// beside it, and a rest timer starts after every set. Design: design/source/src/Workout.html
struct WorkoutView: View {
    let sessionID: UUID

    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var session: SessionPreview?
    @State private var workout: Workout?
    @State private var logged: [LoggedSet] = []
    @State private var previous: [String: [LoggedSet]] = [:]
    @State private var index = 0
    @State private var load = ""
    @State private var reps = ""
    /// Reps in reserve for the set being logged; 4 stands for 4 or more.
    @State private var rir = RIRPicker.startsAt
    /// The rest timer lives on the environment, so it keeps counting after this screen is left.
    private var restEnds: Date? {
        get { environment.live.restEnds }
        nonmutating set { environment.live.restEnds = newValue }
    }
    private var restLength: TimeInterval {
        get { environment.live.restLength }
        nonmutating set { environment.live.restLength = newValue }
    }
    /// A logged set being changed.
    @State private var editing: SetEdit?

    private var store: AZStore { environment.store }
    private var units: UnitSystem { environment.units }

    var body: some View {
        Group {
            if let session, let workout {
                live(session, workout)
            } else {
                VStack(spacing: 0) {
                    TopBar(title: "Workout") {
                        IconButton(systemImage: "chevron.down", label: "Close") { dismiss() }
                    } trailing: {
                        Color.clear.frame(width: 44, height: 44)
                    }
                    Spacer()
                    Text("This session isn't in your plan.").font(.az(17, .semibold)).foregroundStyle(AZColor.muted)
                    Spacer()
                }
            }
        }
        .azScreen()
        .task { start() }
        .sheet(item: $editing) { edit in
            EditSetSheet(edit: edit) {
                logged = workout.flatMap { try? store.sets(in: $0.id) } ?? logged
                fillInputs()
                environment.changed()
            }
        }
    }

    private func start() {
        guard workout == nil,
            let today = try? store.weekSessions(today: environment.today).first(where: { $0.session.id == sessionID }),
            let started = try? store.startWorkout(today.session, today: environment.today)
        else { return }
        session = today
        workout = started
        if environment.live.workoutID != started.id {
            environment.live.begin(workout: started, sessionID: today.session.id, sessionName: today.session.name)
        }
        logged = (try? store.sets(in: started.id)) ?? []
        previous = (try? store.previousSets(exerciseIDs: today.lines.map(\.exerciseID), before: environment.today)) ?? [:]
        // Resume at the first exercise that still has sets to do.
        index = today.lines.firstIndex { line in logged.filter { $0.exerciseID == line.exerciseID }.count < line.sets } ?? 0
        syncLive()
        fillInputs()
        environment.changed()
    }

    // MARK: Live

    private func live(_ session: SessionPreview, _ workout: Workout) -> some View {
        let line = session.lines[index]
        let done = logged.filter { $0.exerciseID == line.exerciseID }
        let totalSets = session.lines.reduce(0) { $0 + $1.sets }
        return VStack(spacing: 0) {
            TopBar {
                IconButton(systemImage: "chevron.down", label: "Minimize") { dismiss() }
            } center: {
                VStack(spacing: 0) {
                    Text(session.session.name).font(.az(17, .heavy))
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(Self.clock(context.date.timeIntervalSince(workout.startedAt)))
                            .font(.az(14)).foregroundStyle(AZColor.muted).monospacedDigit()
                    }
                }
            } trailing: {
                PillButton(title: "Finish", style: .accent, height: 44) { finish(workout) }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            ForEach(session.lines.indices, id: \.self) { i in
                                let l = session.lines[i]
                                let count = logged.filter { $0.exerciseID == l.exerciseID }.count
                                MeterBar(value: Double(min(count, l.sets)) / Double(max(l.sets, 1)), height: 6)
                            }
                        }
                        Text("\(logged.count) of \(totalSets) sets").font(.az(13.5, .semibold)).foregroundStyle(AZColor.muted)
                            .monospacedDigit()
                    }
                    .padding(.top, 18)

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Exercise \(index + 1) of \(session.lines.count)").font(.az(13, .bold)).foregroundStyle(AZColor.accent)
                            HStack(spacing: 6) {
                                Text(line.name).font(.az(28, .heavy)).tracking(-0.56).lineLimit(2)
                                if line.swappedFrom != nil { DivMark(size: 20) }
                            }
                            Text("\(line.prescription) · rest \(Self.clock(rest(for: line)))").font(.az(14.5))
                                .foregroundStyle(AZColor.muted)
                        }
                        Spacer()
                    }
                    .padding(.top, 20)

                    setTable(line, done: done).padding(.horizontal, -10).padding(.top, 20)

                    HStack(spacing: 10) {
                        if index > 0 {
                            PillButton(title: "Previous", systemImage: "chevron.left", style: .fill) { move(-1) }
                        }
                        Spacer()
                        if index < session.lines.count - 1 {
                            PillButton(title: "Next exercise", style: .fill) { move(1) }
                        }
                    }
                    .padding(.top, 18)

                    if index < session.lines.count - 1 {
                        let next = session.lines[index + 1]
                        SectionLabel(text: "Up next").padding(.top, 22)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(next.name).font(.az(16, .bold))
                                if next.swappedFrom != nil { DivMark(size: 16) }
                            }
                            Text(next.swappedFrom.map { "Swapped in for \($0.lowercased()) · \(next.prescription)" } ?? next.prescription)
                                .font(.az(14)).foregroundStyle(AZColor.muted)
                        }
                        .frame(minHeight: 56)
                    }
                }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.bottom, 110)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .overlay(alignment: .bottom) {
            if let restEnds { restBar(restEnds) }
        }
    }

    // MARK: Sets

    private func setTable(_ line: SessionPreview.Line, done: [LoggedSet]) -> some View {
        let last = previous[line.exerciseID] ?? []
        let unit = units.liftLoad == .lb ? "lb" : "kg"
        return VStack(spacing: 4) {
            SetRow(set: "Set", previous: "Previous", target: "Target", unit: unit, state: .header)
            ForEach(Array(done.enumerated()), id: \.element.id) { i, set in
                Button {
                    editing = SetEdit(set: set, number: i + 1, exercise: line.name)
                } label: {
                    SetRow(
                        set: "\(i + 1)", previous: previousText(last, i), target: line.reps,
                        kg: Self.number(units.loadValue(set.loadKg)), reps: "\(set.reps)", state: .done,
                        missedReps: set.reps < line.repMin
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Change this set")
            }
            if !done.isEmpty {
                Text("Tap a finished set to change it.").font(.az(12.5)).foregroundStyle(AZColor.faint)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            }
            if done.count < line.sets {
                SetRow(
                    set: "\(done.count + 1)", previous: previousText(last, done.count), target: line.reps,
                    load: $load, repsText: $reps, unit: unit, state: .current
                ) { log(line, position: done.count) }
                RIRPicker(value: $rir).padding(.horizontal, 10).padding(.bottom, 4)
                ForEach(done.count + 1..<line.sets, id: \.self) { i in
                    SetRow(set: "\(i + 1)", previous: previousText(last, i), target: line.reps, state: .upcoming)
                }
            } else {
                Text("All \(line.sets) sets done.").font(.az(14.5)).foregroundStyle(AZColor.muted).padding(.horizontal, 10)
                    .padding(.top, 6)
            }
        }
    }

    private func previousText(_ sets: [LoggedSet], _ i: Int) -> String {
        guard i < sets.count else { return "-" }
        return "\(Self.number(units.loadValue(sets[i].loadKg))) × \(sets[i].reps)"
    }

    /// Starts the inputs from this workout's last set, else last time's matching set, else empty.
    private func fillInputs() {
        guard let session else { return }
        let line = session.lines[index]
        let done = logged.filter { $0.exerciseID == line.exerciseID }
        let source = done.last ?? previous[line.exerciseID]?[safe: done.count] ?? previous[line.exerciseID]?.last
        load = source.map { Self.number(units.loadValue($0.loadKg)) } ?? ""
        reps = source.map { "\($0.reps)" } ?? "\(line.repMax)"
        // Last set's effort this workout, else the usual 2.
        rir = done.last?.rir.map { Int($0) } ?? RIRPicker.startsAt
    }

    private func log(_ line: SessionPreview.Line, position: Int) {
        guard let workout, let value = Double(load.replacingOccurrences(of: ",", with: ".")), let count = Int(reps), count > 0
        else { return }
        let set = LoggedSet(
            workoutID: workout.id, exerciseID: line.exerciseID, position: logged.count, loadKg: units.loadKg(value), reps: count,
            rir: Double(rir))
        do {
            try store.logSet(set)
        } catch {
            return
        }
        logged.append(set)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        restLength = rest(for: line)
        restEnds = .now.addingTimeInterval(restLength)
        if logged.filter({ $0.exerciseID == line.exerciseID }).count >= line.sets, index < (session?.lines.count ?? 1) - 1 {
            index += 1
        }
        syncLive()
        fillInputs()
        environment.changed()
    }

    /// What the bar and the Live Activity show: the exercise up next, and the sets done out of all of them.
    private func syncLive() {
        guard let session, workout != nil else { return }
        let next = session.lines.first { line in logged.filter { $0.exerciseID == line.exerciseID }.count < line.sets }
        environment.live.progress(
            exercise: next?.name ?? session.lines.last?.name ?? "", setsDone: logged.count,
            setsTotal: session.lines.reduce(0) { $0 + $1.sets })
    }

    private func move(_ delta: Int) {
        index = max(0, min((session?.lines.count ?? 1) - 1, index + delta))
        fillInputs()
    }

    private func finish(_ workout: Workout) {
        environment.endLiveWorkout()
        dismiss()
    }

    /// Heavy lifts (fatigue 3 and up) rest 2:30, the rest 1:30.
    private func rest(for line: SessionPreview.Line) -> TimeInterval {
        (Library.standard.exercise(line.exerciseID)?.fatigueCost ?? 3) >= 3 ? 150 : 90
    }

    // MARK: Rest timer

    private func restBar(_ ends: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, ends.timeIntervalSince(context.date))
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(left == 0 ? "Rest done" : "Rest").font(.az(13)).foregroundStyle(.white.opacity(0.62))
                    Text(Self.clock(left)).font(.az(24, .heavy)).monospacedDigit()
                }
                Spacer()
                Button("+15s") {
                    restEnds = ends.addingTimeInterval(15)
                    restLength += 15
                }
                .font(.az(14, .bold))
                .padding(.horizontal, 18).frame(height: 48)
                .background(AZColor.rest2, in: .rect(cornerRadius: 16, style: .continuous))
                Button(left == 0 ? "Close" : "Skip") { restEnds = nil }
                    .font(.az(14, .bold))
                    .foregroundStyle(AZColor.Camera.tagInk)
                    .padding(.horizontal, 20).frame(height: 48)
                    .background(.white, in: .rect(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.leading, 22)
            .padding(.trailing, 10)
            .frame(height: 72)
            .background(alignment: .topLeading) {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        AZColor.rest
                        AZColor.accent.frame(width: geo.size.width * (1 - left / max(restLength, 1)), height: 4)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, .light)
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
        }
    }

    // MARK: Formatting

    /// "1:34" or "1:02:05"
    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "82.5" or "80"
    static func number(_ value: Double) -> String {
        let step = (value / 0.25).rounded() * 0.25
        return step.formatted(.number.precision(.fractionLength(0...2)))
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// A logged set picked to be changed.
struct SetEdit: Identifiable {
    var set: LoggedSet
    /// Its number within the exercise, from 1.
    var number: Int
    var exercise: String

    var id: UUID { self.set.id }
}

/// Changing a set after it was performed: weight, reps and reps left. Fields left as they were keep their exact
/// saved value.
struct EditSetSheet: View {
    let edit: SetEdit
    var onSaved: () -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var load = ""
    @State private var reps = ""
    /// -1 when the set has no RIR and none was picked.
    @State private var rir = -1
    @State private var problem: String?

    private var units: UnitSystem { environment.units }
    private var unit: String { units.liftLoad == .lb ? "lb" : "kg" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Set \(edit.number)").font(.az(20, .heavy))
                    Text(edit.exercise).font(.az(14.5)).foregroundStyle(AZColor.muted)
                }
                Spacer()
                PillButton(title: "Cancel", style: .fill) { dismiss() }
            }
            HStack(spacing: 10) {
                field("Weight (\(unit))", text: $load, keyboard: .decimalPad)
                field("Reps", text: $reps, keyboard: .numberPad)
            }
            RIRPicker(value: $rir)
            if let problem {
                Text(problem).font(.az(14)).foregroundStyle(AZColor.lagging)
            }
            Spacer(minLength: 0)
            PrimaryButton(title: "Save set") { save() }
        }
        .padding(20)
        .azScreen()
        .presentationDetents([.height(360)])
        .onAppear {
            load = originalLoad
            reps = "\(edit.set.reps)"
            rir = originalRIR
        }
    }

    private var originalLoad: String { WorkoutView.number(units.loadValue(edit.set.loadKg)) }
    private var originalRIR: Int { edit.set.rir.map { min(Int($0), 4) } ?? -1 }

    private func field(_ label: String, text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(text: label)
            TextField("", text: text)
                .keyboardType(keyboard)
                .font(.az(20, .heavy))
                .monospacedDigit()
                .padding(.horizontal, 16)
                .frame(height: 54)
                .background(AZColor.fill, in: .rect(cornerRadius: 16, style: .continuous))
                .accessibilityLabel(label)
                .onChange(of: text.wrappedValue) { problem = nil }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func save() {
        let typed = Double(load.replacingOccurrences(of: ",", with: "."))
        guard let count = Int(reps), let typed else {
            problem = "Enter a weight and the reps."
            return
        }
        let kg = load == originalLoad ? edit.set.loadKg : units.loadKg(typed)
        let effort = rir == originalRIR ? edit.set.rir : Double(rir)
        do {
            try environment.store.correctSet(edit.set.id, loadKg: kg, reps: count, rir: effort)
        } catch is SetProblem {
            problem = "Reps need to be at least 1, and the weight can't be negative."
            return
        } catch {
            problem = "Couldn't save it: \(error.localizedDescription)"
            return
        }
        onSaved()
        dismiss()
    }
}

/// How many more reps the set had in it: 0 (failure) to 4+. Rounded squares, never circles (D-013).
struct RIRPicker: View {
    /// Picked before the first set, so a typical set is one tap. The person's answer is what's saved.
    static let startsAt = 2

    @Binding var value: Int

    var body: some View {
        HStack(spacing: 6) {
            Text("Reps left").font(.az(13, .semibold)).foregroundStyle(AZColor.muted)
            Spacer(minLength: 4)
            ForEach(0..<5) { n in
                let on = value == n
                Button {
                    value = n
                } label: {
                    Text(n == 4 ? "4+" : "\(n)")
                        .font(.az(14.5, .bold))
                        .monospacedDigit()
                        .foregroundStyle(on ? .white : AZColor.ink)
                        .frame(width: 44, height: 34)
                        .background(on ? AZColor.accent : AZColor.fill, in: .rect(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(n == 4 ? "4 or more reps left" : n == 1 ? "1 rep left" : "\(n) reps left")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(height: 40)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reps in reserve")
    }
}

/// One row of the set table: set number, last time, the target, weight, reps and the check.
private struct SetRow: View {
    enum State { case header, done, current, upcoming }

    var set: String
    var previous: String
    var target: String
    var kg = ""
    var reps = ""
    var load: Binding<String>?
    var repsText: Binding<String>?
    var unit = "kg"
    var state: State
    var missedReps = false
    var onLog: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Text(set).fontWeight(state == .header ? .semibold : .bold).frame(width: 28, alignment: .leading)
            Text(previous).foregroundStyle(AZColor.faint).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
            Text(target).foregroundStyle(state == .header ? AZColor.faint : AZColor.muted)
                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
            if state == .header {
                Text(unit).frame(width: 60)
                Text("Reps").frame(width: 50)
                Color.clear.frame(width: 36, height: 1)
            } else if state == .current, let load, let repsText {
                input(load, keyboard: .decimalPad, label: "Weight in \(unit)").frame(width: 60)
                input(repsText, keyboard: .numberPad, label: "Reps").frame(width: 50)
                Button(action: onLog) {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(AZColor.accent, in: .rect(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Log set \(set)")
                .frame(width: 36)
            } else {
                field(kg).frame(width: 60)
                field(reps, color: missedReps ? AZColor.accent : AZColor.ink).frame(width: 50)
                check.frame(width: 36)
            }
        }
        .font(state == .header ? .az(13, .semibold) : .az(15.5))
        .foregroundStyle(state == .header ? AZColor.faint : AZColor.ink)
        .monospacedDigit()
        .padding(.horizontal, 10)
        .frame(height: state == .header ? 28 : 52)
        .background(state == .current ? AZColor.fill : .clear, in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func input(_ text: Binding<String>, keyboard: UIKeyboardType, label: String) -> some View {
        TextField("", text: text)
            .keyboardType(keyboard)
            .multilineTextAlignment(.center)
            .fontWeight(.bold)
            .frame(height: 38)
            .background(AZColor.card, in: .rect(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(label)
    }

    private func field(_ value: String, color: Color = AZColor.ink) -> some View {
        Text(value.isEmpty ? " " : value)
            .fontWeight(.bold)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(state == .upcoming ? Color.clear : AZColor.fill, in: .rect(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var check: some View {
        if state == .done {
            Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(AZColor.accent, in: .rect(cornerRadius: 12, style: .continuous))
        } else {
            Color.clear.frame(width: 34, height: 34)
        }
    }
}

#Preview {
    NavigationStack { WorkoutView(sessionID: UUID()) }.environment(Router()).environment(AppEnvironment.preview())
}
