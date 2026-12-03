import AZMath
import AZModel
import AZStore
import SwiftUI

/// The live session: a planned session's exercises one at a time. Each set is logged as lifted, with last time's numbers
/// beside it, and a rest timer starts after every set. The weight is filled in, and Div coaches after each set, all on the
/// phone (D-041). Design: design/source/src/Workout.html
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
    /// The person picked `rir` for this set. Until then it's only where the picker starts, and coaching doesn't read it.
    @State private var rirGiven = false
    /// What the fields were filled with, and why.
    @State private var fill = StartingWeight.Fill(loadKg: nil, source: .planned)
    @State private var person = StartingWeight.Person()
    @State private var asking: AskDivSheet.Request?
    @State private var problem: String?
    @FocusState private var focus: SetField?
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var coach: WorkoutCoaching {
        get { environment.live.coach }
        nonmutating set { environment.live.coach = newValue }
    }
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
                // The person typed the set over, effort included, and advice on the old numbers no longer holds.
                coach.effortNotGiven.remove(edit.set.id)
                coach.decided[edit.set.exerciseID] = nil
                coach.card = nil
                fillInputs()
                environment.changed()
            }
        }
        .sheet(item: $asking) { request in
            if let line {
                AskDivSheet(
                    request: request, exercise: line.name,
                    suggestions: SetCoach.suggestions(for: Library.standard.exercise(line.exerciseID))
                ) { context(question: request.question) }
            }
        }
        // Div or the person changed the plan (a swap from Ask Div, say), here or on the Mac.
        .onChange(of: environment.revision) { reloadPlan() }
        .onChange(of: environment.bridge.lastSynced) { reloadPlan() }
    }

    private func start() {
        guard workout == nil,
            var today = try? store.weekSessions(today: environment.today).first(where: { $0.session.id == sessionID }),
            let started = try? store.startWorkout(today.session, today: environment.today)
        else { return }
        workout = started
        if environment.live.workoutID != started.id {
            environment.live.begin(workout: started, sessionID: today.session.id, sessionName: today.session.name)
        }
        logged = (try? store.sets(in: started.id)) ?? []
        today.lines = today.lines(with: logged)
        session = today
        person = (try? store.startingWeightPerson(today: environment.today)) ?? person
        previous = (try? store.previousSets(exerciseIDs: today.lines.map(\.exerciseID), before: environment.today)) ?? [:]
        // Resume at the first exercise that still has sets to do.
        index = today.lines.firstIndex { line in logged.filter { $0.exerciseID == line.exerciseID }.count < line.sets } ?? 0
        syncLive()
        fillInputs()
        environment.changed()
    }

    /// Reads the plan again after it changed. Logged sets stay, under the exercise they were done on.
    private func reloadPlan() {
        guard let old = session, let current = line,
            var new = (try? store.weekSessions(today: environment.today))?.first(where: { $0.session.id == sessionID })
        else { return }
        new.lines = new.lines(with: logged)
        guard new.lines != old.lines, !new.lines.isEmpty else { return }
        previous = (try? store.previousSets(exerciseIDs: new.lines.map(\.exerciseID), before: environment.today)) ?? previous
        session = new
        // The same row of the plan, which after a swap is the new exercise.
        index = new.lines.firstIndex { $0.id == current.id } ?? new.lines.firstIndex { $0.exerciseID == current.exerciseID } ?? 0
        guard let now = line, now != current else { return syncLive() }
        if now.exerciseID != current.exerciseID { coach.card = nil }
        // A load the person just approved counts for the next set too, over the coaching so far.
        if now.exerciseID == current.exerciseID, now.loadKg != current.loadKg, let planned = now.loadKg, var advice = advice(now) {
            advice.nextLoadKg = LiftLoads.shown(planned, for: Library.standard.exercise(now.exerciseID), units: units)
            coach.decided[now.exerciseID] = .init(setsDone: sets(of: now).count, advice: advice)
        }
        syncLive()
        fillInputs()
    }

    private var line: SessionPreview.Line? { session?.lines[safe: index] }
    private func sets(of line: SessionPreview.Line) -> [LoggedSet] { logged.filter { $0.exerciseID == line.exerciseID } }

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
                    // One block per exercise, one tick per set. The exercise on screen is taller, and its next set is
                    // outlined, so it's clear where you are.
                    let currentDone = min(logged.filter { $0.exerciseID == line.exerciseID }.count, line.sets)
                    HStack(spacing: 12) {
                        HStack(alignment: .center, spacing: 6) {
                            ForEach(session.lines.indices, id: \.self) { i in
                                let l = session.lines[i]
                                let count = min(logged.filter { $0.exerciseID == l.exerciseID }.count, l.sets)
                                let isCurrent = i == index
                                HStack(spacing: 2) {
                                    ForEach(0..<max(l.sets, 1), id: \.self) { s in
                                        Capsule()
                                            .fill(s < count ? AZColor.accent : isCurrent ? AZColor.ghost : AZColor.track)
                                            .overlay {
                                                if isCurrent, s == count { Capsule().strokeBorder(AZColor.ink, lineWidth: 1.5) }
                                            }
                                    }
                                }
                                // Every exercise gets the same width, split into its sets.
                                .frame(height: isCurrent ? 12 : 6)
                                .frame(minWidth: 0, maxWidth: .infinity)
                            }
                        }
                        .accessibilityHidden(true)
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(currentDone >= line.sets ? "All Sets Done" : "Set \(currentDone + 1) of \(line.sets)")
                                .font(.az(13.5, .bold)).foregroundStyle(AZColor.ink)
                            Text("\(logged.count) of \(totalSets) Total").font(.az(12, .semibold)).foregroundStyle(AZColor.muted)
                        }
                        .monospacedDigit()
                        .fixedSize()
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

                    Button {
                        asking = .init()
                    } label: {
                        HStack(spacing: 8) {
                            DivAvatar(size: 26)
                            Text("Ask Div").font(.az(14.5, .bold))
                        }
                        .padding(.leading, 9)
                        .padding(.trailing, 16)
                        .frame(height: 44)
                        .background(AZColor.fill, in: .rect(cornerRadius: AZRadius.tile, style: .continuous))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Questions about \(line.name)")
                    .padding(.top, 12)

                    setTable(line, done: done).padding(.horizontal, -10).padding(.top, 20)

                    HStack(spacing: 10) {
                        if index > 0 {
                            PillButton(title: "Previous", systemImage: "chevron.left", style: .fill) { move(-1) }
                        }
                        Spacer()
                        if index < session.lines.count - 1 {
                            PillButton(title: "Next Exercise", style: .fill) { move(1) }
                        }
                    }
                    .padding(.top, 18)

                    if index < session.lines.count - 1 {
                        let next = session.lines[index + 1]
                        SectionLabel(text: "Up Next").padding(.top, 22)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(next.name).font(.az(16, .bold))
                                if next.swappedFrom != nil { DivMark(size: 16) }
                            }
                            Text(next.swappedFrom.map { "Swapped In for \($0) · \(next.prescription)" } ?? next.prescription)
                                .font(.az(14)).foregroundStyle(AZColor.muted)
                        }
                        .frame(minHeight: 56)
                    }
                }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        .dismissesKeyboardOnTap()
        .selectsNumbersOnFocus()
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
    }

    /// Div's card and the rest timer, or Done above the number pad. An inset, so it never covers the rows.
    private var bottomBar: some View {
        VStack(spacing: 8) {
            if focus != nil {
                KeyboardDoneBar {
                    focus = nil
                } leading: {
                    if restEnds != nil {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let left = environment.live.restLeft(at: context.date) ?? 0
                            Text(left > 0 ? "Rest \(Self.clock(left))" : "Rest Done").font(.az(14.5, .semibold))
                                .foregroundStyle(AZColor.muted).monospacedDigit()
                        }
                    }
                }
            } else {
                if let card = coach.card {
                    divCard(card).id(card.id).padding(.horizontal, 16)
                        .transition(DivCard.transition(reduceMotion: reduceMotion))
                }
                if let restEnds { restBar(restEnds) }
            }
        }
        .animation(DivCard.animation(reduceMotion: reduceMotion), value: coach.card?.id)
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
                    load: $load, repsText: $reps, focus: $focus, unit: unit, state: .current, byDiv: changedByDiv(done)
                ) { log(line, position: done.count) }
                fillNote(line, done: done)
                RIRPicker(
                    value: Binding(
                        get: { rir },
                        set: {
                            rir = $0
                            rirGiven = true
                        })
                ).padding(.horizontal, 10).padding(.bottom, 4)
                ForEach(done.count + 1..<line.sets, id: \.self) { i in
                    SetRow(
                        set: "\(i + 1)", previous: previousText(last, i), target: line.reps,
                        kg: startingWeight(line, index: i).loadKg.map { Self.number(units.loadValue($0)) } ?? "", state: .upcoming)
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

    /// Fills the weight and reps for the next set, so there's nothing to guess. Effort starts over with each set.
    private func fillInputs() {
        guard let line else { return }
        let done = sets(of: line)
        fill = startingWeight(line, index: done.count)
        load = filledText
        reps = "\(advice(line)?.nextReps ?? line.repMax)"
        rir = RIRPicker.startsAt
        rirGiven = false
        problem = nil
    }

    private var filledText: String { fill.loadKg.map { Self.number(units.loadValue($0)) } ?? "" }

    private func startingWeight(_ line: SessionPreview.Line, index: Int) -> StartingWeight.Fill {
        StartingWeight.fill(
            Library.standard.exercise(line.exerciseID), index: index, repMax: line.repMax, coachedKg: advice(line)?.nextLoadKg,
            plannedKg: line.loadKg, previousKg: previous[line.exerciseID]?.map(\.loadKg) ?? [], person: person, units: units)
    }

    /// Div's coaching changed the weight, and the field still has it.
    private func changedByDiv(_ done: [LoggedSet]) -> Bool {
        guard fill.source == .coaching, load == filledText, let next = fill.loadKg, let last = done.last else { return false }
        return abs(next - last.loadKg) > 0.1
    }

    /// Where the weight came from, while it's still the one filled in.
    @ViewBuilder
    private func fillNote(_ line: SessionPreview.Line, done: [LoggedSet]) -> some View {
        let perHand = LiftLoads.isPerHand(Library.standard.exercise(line.exerciseID)) ? " Per dumbbell." : ""
        let untouched = load == filledText
        if let problem {
            note(problem, byDiv: false)
        } else if untouched {
            switch fill.source {
            case .coaching:
                if changedByDiv(done) { note("Div set this weight for today. Change it if you like.", byDiv: true) }
            case .relatedLift(let name):
                note("Div's starting guess, from your \(name).\(perHand) Adjust it if it feels off.", byDiv: true)
            case .bodyWeight:
                note("Div's starting guess, from your body weight.\(perHand) Light on purpose, so adjust it.", byDiv: true)
            case .unknown(let why): note(why, byDiv: false)
            case .lastTime: note("Same weight as last time.", byDiv: false)
            case .planned, .noWeightNeeded: EmptyView()
            }
        }
    }

    private func note(_ text: String, byDiv: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            if byDiv { DivMark(size: 16).accessibilityHidden(true) }
            Text(text).font(.az(13)).foregroundStyle(byDiv ? AZColor.divMuted : AZColor.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
    }

    private func log(_ line: SessionPreview.Line, position: Int) {
        guard let workout else { return }
        guard let value = Double(load.replacingOccurrences(of: ",", with: ".")), value >= 0, let count = Int(reps), count > 0 else {
            problem = "Enter a weight and the reps first."
            return
        }
        let usedGuess = fill.source.isGuess && load == filledText
        let set = LoggedSet(
            workoutID: workout.id, exerciseID: line.exerciseID, position: logged.count, loadKg: units.loadKg(value), reps: count,
            rir: Double(rir))
        do {
            try store.logSet(set)
        } catch {
            return
        }
        logged.append(set)
        focus = nil
        if !rirGiven { coach.effortNotGiven.insert(set.id) }
        if usedGuess { coach.guessed.insert(line.exerciseID) }
        person = (try? store.startingWeightPerson(today: environment.today)) ?? person
        let advice = showAdvice(after: line)
        restLength = rest(for: line) + TimeInterval(advice?.extraRestS ?? 0)
        restEnds = .now.addingTimeInterval(restLength)
        if logged.filter({ $0.exerciseID == line.exerciseID }).count >= line.sets, index < (session?.lines.count ?? 1) - 1 {
            index += 1
        }
        syncLive()
        fillInputs()
        environment.changed()
    }

    // MARK: Coaching

    private func situation(_ line: SessionPreview.Line) -> SetCoach.Situation {
        SetCoach.Situation(
            exercise: Library.standard.exercise(line.exerciseID), name: line.name, sets: line.sets, repMin: line.repMin,
            repMax: line.repMax, targetRIR: line.effectiveTargetRIR,
            done: sets(of: line).map { .init(loadKg: $0.loadKg, reps: $0.reps, rir: coach.effortNotGiven.contains($0.id) ? nil : $0.rir) },
            plannedKg: line.loadKg, startedFromGuess: coach.guessed.contains(line.exerciseID), units: units,
            mayAdjust: environment.profile?.autonomy.workoutTweaks ?? true, asked: coach.asked[line.exerciseID] ?? [])
    }

    /// The coaching that stands for the next set: what the person answered, else the rules on the sets so far.
    private func advice(_ line: SessionPreview.Line) -> SetCoach.Advice? {
        if let decided = coach.decided[line.exerciseID], decided.setsDone == sets(of: line).count { return decided.advice }
        return SetCoach.advise(situation(line))
    }

    /// Div's card after a set. It replaces the one before, answered or not.
    private func showAdvice(after line: SessionPreview.Line) -> SetCoach.Advice? {
        coach.decided[line.exerciseID] = nil
        guard let advice = advice(line) else { return nil }
        coach.card = .init(exerciseID: line.exerciseID, advice: advice, question: advice.question)
        if let kind = advice.question?.kind { coach.asked[line.exerciseID, default: []].insert(kind) }
        return advice
    }

    private func divCard(_ card: WorkoutCoaching.Card) -> some View {
        let asked = card.question
        let stopped = card.advice.call == .stop
        let last = logged.last { $0.exerciseID == card.exerciseID }
        let changes = !card.advice.exerciseDone && last.map { abs($0.loadKg - card.advice.nextLoadKg) > 0.1 } ?? false
        var answers = asked?.answers.map { answer in
            DivCard.Answer(title: answer.title, isMain: answer != .chat) { answered(answer, card) }
        }
        if asked == nil, let undo = card.undo {
            answers = [
                .init(title: "Undo", isMain: false) { undoAnswer(undo, card) },
                .init(title: "Chat", isMain: false) { chat(about: card) },
            ]
        } else if asked == nil, stopped, !card.advice.exerciseDone {
            answers = [.init(title: "Chat", isMain: false) { chat(about: card) }]
            if index < (session?.lines.count ?? 1) - 1 {
                answers?.insert(
                    .init(title: "Next Exercise") {
                        coach.card = nil
                        move(1)
                    }, at: 0)
            }
        }
        return DivCard(
            text: card.text, mood: Self.mood(card), tone: asked != nil || changes ? .change : .settled, answers: answers ?? []
        ) { coach.card = nil }
    }

    private static func mood(_ card: WorkoutCoaching.Card) -> DivAvatar.Mood {
        switch card.question?.kind {
        case .painOrTired: return .wow
        case .easy, .goUp: return .curious
        case .goDown: return .side
        case nil: break
        }
        switch card.advice.call {
        case .raiseLoad: return .proud
        case .keep: return card.advice.exerciseDone ? .proud : .curious
        case .lowerReps, .lowerLoad: return .side
        case .stop: return .wow
        }
    }

    private func answered(_ answer: SetCoach.Question.Answer, _ card: WorkoutCoaching.Card) {
        if answer == .chat { return chat(about: card) }
        guard let line = session?.lines.first(where: { $0.exerciseID == card.exerciseID }),
            let advice = SetCoach.advise(situation(line), answered: answer)
        else { return coach.card = nil }
        guard let question = card.question else { return }
        var undo = WorkoutCoaching.Undo(
            advice: card.advice, question: question,
            decided: coach.decided[line.exerciseID])
        // The person said the set was easy, so that's its effort now.
        if answer == .yes, let set = sets(of: line).last {
            undo.set = .init(id: set.id, rir: set.rir, notGiven: coach.effortNotGiven.contains(set.id))
            try? store.correctSet(set.id, loadKg: set.loadKg, reps: set.reps, rir: SetCoach.easyRIR)
            coach.effortNotGiven.remove(set.id)
            logged = workout.flatMap { try? store.sets(in: $0.id) } ?? logged
            environment.changed()
        }
        if answer == .tired, let ends = restEnds, card.advice.extraRestS == 0 {
            restEnds = ends.addingTimeInterval(60)
            restLength += 60
            undo.extendedRest = true
        }
        coach.decided[line.exerciseID] = .init(setsDone: sets(of: line).count, advice: advice)
        coach.card = .init(exerciseID: line.exerciseID, advice: advice, undo: undo)
        fillInputs()
    }

    /// Takes the answer back and asks the question again.
    private func undoAnswer(_ undo: WorkoutCoaching.Undo, _ card: WorkoutCoaching.Card) {
        if let effort = undo.set, let set = logged.first(where: { $0.id == effort.id }) {
            try? store.correctSet(set.id, loadKg: set.loadKg, reps: set.reps, rir: effort.rir)
            if effort.notGiven { coach.effortNotGiven.insert(set.id) }
            logged = workout.flatMap { try? store.sets(in: $0.id) } ?? logged
            environment.changed()
        }
        // Only while the rest is still running; once it's over there's nothing to take back.
        if undo.extendedRest, let ends = restEnds, ends > .now {
            restEnds = ends.addingTimeInterval(-60)
            restLength = max(60, restLength - 60)
        }
        coach.decided[card.exerciseID] = undo.decided
        coach.card = .init(exerciseID: card.exerciseID, advice: undo.advice, question: undo.question)
        fillInputs()
    }

    private func chat(about card: WorkoutCoaching.Card) {
        asking = .init(question: card.undo?.question.text ?? card.text)
        coach.card = nil
    }

    /// What Div gets with a question asked now. Only what's on the screen and in the log.
    private func context(question: String?) -> WorkoutContext? {
        guard let session, let line else { return nil }
        let label = { (kg: Double) in LiftLoads.label(kg, units: units) }
        let done = sets(of: line)
        let typed = Double(load.replacingOccurrences(of: ",", with: ".")).map(units.loadKg)
        let left = environment.live.restLeft(at: .now).map { Int($0.rounded()) } ?? 0
        let from: String =
            if load != filledText { "typed by them" } else {
                switch fill.source {
                case .coaching: "your coaching today"
                case .planned: "their plan"
                case .lastTime: "last time"
                case .relatedLift(let name): "your starting guess from their \(name)"
                case .bodyWeight: "your starting guess from body weight"
                case .noWeightNeeded: "body weight exercise"
                case .unknown: "nothing to go on"
                }
            }
        let hasNext = done.count < line.sets
        return WorkoutContext(
            session: session.session.name, exercise: line.name, liftUnit: units.liftLoad == .lb ? "lb" : "kg", sets: line.sets,
            repMin: line.repMin, repMax: line.repMax, targetRir: line.effectiveTargetRIR,
            plannedLoad: line.loadKg.map { label(LiftLoads.shown($0, for: Library.standard.exercise(line.exerciseID), units: units)) },
            done: done.map { .init(load: label($0.loadKg), reps: $0.reps, rir: coach.effortNotGiven.contains($0.id) ? nil : $0.rir) },
            nextLoad: hasNext ? typed.map(label) : nil, nextLoadFrom: hasNext ? from : nil, nextReps: hasNext ? Int(reps) : nil,
            coaching: advice(line)?.message, question: question, restLeftS: left > 0 ? left : nil,
            upNext: session.lines.dropFirst(index + 1).map(\.name))
    }

    /// What the bar and the Live Activity show: the exercise up next, and the sets done out of all of them.
    private func syncLive() {
        guard let session, workout != nil else { return }
        environment.live.progress(lines: session.lines, logged: logged, current: line == nil ? nil : index)
    }

    private func move(_ delta: Int) {
        index = max(0, min((session?.lines.count ?? 1) - 1, index + delta))
        syncLive()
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
            let left = environment.live.restLeft(at: context.date) ?? 0
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(left == 0 ? "Rest Done" : "Rest").font(.az(13)).foregroundStyle(.white.opacity(0.62))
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

/// The two number fields of a set.
enum SetField: Hashable { case load, reps }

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
    @FocusState private var focus: SetField?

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
                field("Weight (\(unit))", text: $load, keyboard: .decimalPad, .load)
                field("Reps", text: $reps, keyboard: .numberPad, .reps)
            }
            RIRPicker(value: $rir)
            if let problem {
                Text(problem).font(.az(14)).foregroundStyle(AZColor.lagging)
            }
            Spacer(minLength: 0)
            PrimaryButton(title: "Save Set") { save() }
        }
        .padding(20)
        .azScreen()
        .dismissesKeyboardOnTap()
        .selectsNumbersOnFocus()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if focus != nil {
                KeyboardDoneBar {
                    focus = nil
                } leading: {
                    EmptyView()
                }
            }
        }
        .presentationDetents([.height(360)])
        .onAppear {
            load = originalLoad
            reps = "\(edit.set.reps)"
            rir = originalRIR
        }
    }

    private var originalLoad: String { WorkoutView.number(units.loadValue(edit.set.loadKg)) }
    private var originalRIR: Int { edit.set.rir.map { min(Int($0), 4) } ?? -1 }

    private func field(_ label: String, text: Binding<String>, keyboard: UIKeyboardType, _ id: SetField) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(text: label)
            TextField("", text: text)
                .keyboardType(keyboard)
                .focused($focus, equals: id)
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
            Text("Reps Left").font(.az(13, .semibold)).foregroundStyle(AZColor.muted)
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
        .accessibilityLabel("Reps in Reserve")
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
    var focus: FocusState<SetField?>.Binding?
    var unit = "kg"
    var state: State
    /// Div's coaching picked the weight for this set.
    var byDiv = false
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
                input(load, .load, keyboard: .decimalPad, label: "Weight in \(unit)").frame(width: 60)
                input(repsText, .reps, keyboard: .numberPad, label: "Reps").frame(width: 50)
                Button(action: onLog) {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(AZColor.accent, in: .rect(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Log Set \(set)")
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
        .background(state == .current ? (byDiv ? AZColor.divTint : AZColor.fill) : .clear, in: .rect(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func input(_ text: Binding<String>, _ id: SetField, keyboard: UIKeyboardType, label: String) -> some View {
        let field = TextField("", text: text)
            .keyboardType(keyboard)
            .multilineTextAlignment(.center)
            .fontWeight(.bold)
            .frame(height: 38)
            .background(AZColor.card, in: .rect(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(label)
        if let focus { field.focused(focus, equals: id) } else { field }
    }

    private func field(_ value: String, color: Color = AZColor.ink) -> some View {
        Text(value.isEmpty ? " " : value)
            .fontWeight(.bold)
            .foregroundStyle(state == .upcoming ? AZColor.muted : color)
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
