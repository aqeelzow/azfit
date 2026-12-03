import AZMath
import AZModel
import SwiftUI

/// First run: Welcome, then five steps (goal, training days, about you, the starting target, connect the Mac bridge). Finishing saves
/// the person, their starting targets and a plan from the template for their days (D-028).
/// Design: design/source/src/Welcome.html, Goal.html, Days.html, Connect.html. About you has no design yet.
struct OnboardingFlow: View {
    enum Step: Hashable { case goal, days, about, target, connect, signIn }

    var onFinish: () -> Void
    @Environment(AppEnvironment.self) private var environment
    @State private var path: [Step] = []
    @State private var answers = OnboardingAnswers()

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView(onStart: { path.append(.goal) }, onSignIn: { path.append(.signIn) })
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .goal: GoalView(pick: $answers.goalPick) { path.append(.days) }
                    case .days: DaysView(weekdays: $answers.weekdays) { path.append(.about) }
                    case .about: AboutYouView(answers: $answers) { path.append(.target) }
                    case .target: TargetStepView(answers: $answers) { path.append(.connect) }
                    case .signIn: SignInView(onSignedIn: onFinish)
                    case .connect:
                        ConnectView {
                            environment.finishOnboarding(
                                answers.profile, weightKg: answers.weightKg, weekdays: answers.weekdays,
                                connectsHealth: answers.healthAsked, healthWeighIn: answers.healthWeighIn)
                            onFinish()
                        }
                    }
                }
        }
        .onChange(of: environment.profile?.id) { _, profileID in
            if profileID == nil { path = [] }
        }
    }
}

/// What onboarding has asked so far. Stored metric, shown in the person's units.
struct OnboardingAnswers {
    var goalPick = 0
    /// The weekdays picked to train on (1 is Monday), starting from the usual 4.
    var weekdays = Set(PlanTemplate.trainingWeekdays[4] ?? [])
    var days: Int { weekdays.count }
    var units = UnitSystem.canadian
    var sex: Sex?
    var age = 30
    var heightCm = 175.26  // 5' 9"
    var weightKg = 77.0
    /// Apple Health was asked for weight on About You, so finishing connects it and reads its history.
    var healthAsked = false
    /// The reading Health filled the weight in with. Nothing is saved until onboarding finishes.
    var healthWeighIn: WeighIn?

    /// The Goal screen's four choices. Strength and health map onto the three goals Div plans for.
    var goal: Goal { [Goal.cut, .build, .build, .recomp][goalPick] }

    var profile: Profile {
        let year = Calendar.current.component(.year, from: .now)
        return Profile(
            sex: sex, birthYear: year - age, heightCm: heightCm, goal: goal, trainingDays: days, units: units)
    }
}

// MARK: - Welcome

struct WelcomeView: View {
    var onStart: () -> Void = {}
    var onSignIn: () -> Void = {}
    @Environment(LaunchLanding.self) private var landing: LaunchLanding?

    var body: some View {
        VStack(spacing: 0) {
            FittedPage { tight in intro(tight: tight) }
            VStack(spacing: 6) {
                PrimaryButton(title: "Get Started", trailingImage: "arrow.right", action: onStart)
                Button(action: onSignIn) {
                    Text("I Already Have an Account")
                        .font(.az(15, .semibold)).foregroundStyle(AZColor.muted)
                        .frame(maxWidth: .infinity, minHeight: 40).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 8)
        }
        .padding(.horizontal, 20)
        .azScreen()
    }

    private func intro(tight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                DivAvatar(size: 34)
                Text("azfit").font(.az(26, .black)).tracking(-1.4)
            }
            .padding(.horizontal, 4)
            .padding(.top, tight ? 6 : 14)

            changesCard(tight: tight).padding(.top, tight ? 10 : 20)

            VStack(alignment: .leading, spacing: tight ? 8 : 12) {
                Text("A Coach That\nActually Adjusts.").font(.az(tight ? 30 : 36, .heavy)).tracking(-0.9)
                Text("Div plans every set and meal, then tunes the plan as your body responds.")
                    .font(.az(15.5)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            .padding(.top, tight ? 14 : 30)
            .padding(.bottom, 12)
        }
    }

    private func changesCard(tight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                DivAvatar(size: 56).launchLanding(landing)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Hi, I'm Div.").font(.az(17, .heavy))
                    Text("Your AI Coach.").font(.az(14)).foregroundStyle(AZColor.divMuted)
                }
            }
            VStack(spacing: tight ? 8 : 10) {
                example("flame.fill", "Raised Calories") {
                    HStack(spacing: 4) {
                        WasValue(value: "2,200")
                        Text("→ 2,350 kcal")
                    }.monospacedDigit()
                }
                example("arrow.left.arrow.right", "Swapped a Lift") { Text("For your tight shoulder") }
                example("calendar", "Moved a Session") { Text("Upper A, to Sunday") }
            }
            .padding(.top, tight ? 12 : 28)
            Spacer(minLength: 12)
            Text("Every change is marked, explained and undoable.").font(.az(13)).foregroundStyle(AZColor.divMuted)
        }
        .padding(EdgeInsets(top: tight ? 14 : 24, leading: 22, bottom: tight ? 14 : 20, trailing: 22))
        .frame(minHeight: tight ? 0 : 372)
        .fixedSize(horizontal: false, vertical: true)
        .background(AZColor.divTint, in: .rect(cornerRadius: 36, style: .continuous))
    }

    private func example<Detail: View>(_ systemImage: String, _ title: String, @ViewBuilder detail: () -> Detail) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AZColor.accent)
                .frame(width: 36, height: 36)
                .background(AZColor.divTint, in: .rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(title).font(.az(14.5, .bold))
                    DivMark(size: 16)
                }
                detail().font(.az(13)).foregroundStyle(AZColor.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text("Undo").font(.az(13.5, .bold)).foregroundStyle(AZColor.divInk)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(AZColor.card, in: .rect(cornerRadius: 20, style: .continuous))
        .shadow(color: AZColor.navShadow, radius: 10, y: 6)
    }
}

// MARK: - Shared step chrome

/// A page that fits on one screen: the roomy layout, the tight one on a small phone, and scrolling only when very large
/// accessibility text fits neither. Not for pages with a text field: the keyboard would swap the layout under it.
struct FittedPage<Content: View>: View {
    @ViewBuilder var content: (_ tight: Bool) -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(false)
            content(true)
            ScrollView { content(true) }.scrollIndicators(.hidden)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Back button, progress bar and a trailing link, then the "Step n of 5" title block.
struct StepHeader: View {
    var progress: Double
    var trailing: String
    var trailingIsLink = true
    var onTrailing: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            BackButton()
            ProgressBar(value: progress).padding(.horizontal, 6)
            Button(action: onTrailing) {
                Text(trailing)
                    .font(.az(15, .semibold))
                    .foregroundStyle(trailingIsLink ? AZColor.muted : AZColor.faint)
                    .monospacedDigit()
                    .padding(.horizontal, 4)
                    .frame(minWidth: 40, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!trailingIsLink)
        }
        .frame(height: 44)
        .padding(.top, 6)
    }

    private struct ProgressBar: View {
        var value: Double
        var body: some View { MeterBar(value: value, height: 6) }
    }
}

struct StepTitle: View {
    static let count = 5
    var step: Int
    var title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Step \(step) of \(Self.count)").font(.az(14, .semibold)).foregroundStyle(AZColor.accent)
            // A long one-line title gets a little smaller before it wraps.
            ViewThatFits(in: .horizontal) {
                Text(title).font(.az(34, .heavy)).tracking(-0.85)
                Text(title).font(.az(30, .heavy)).tracking(-0.75)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}

// MARK: - Goal

struct GoalView: View {
    @Binding var pick: Int
    var onContinue: () -> Void = {}

    private let options = [
        ("flame.fill", "Lose Fat", "About 0.5% of your weight a week"),
        ("dumbbell", "Build Muscle", "Lean gain with a small surplus"),
        ("dumbbell.fill", "Get Stronger", "Bigger numbers on the main lifts"),
        ("heart.fill", "Feel Healthier", "Move well, sleep well, eat well"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(progress: 0.2, trailing: "Skip", onTrailing: onContinue)
            FittedPage { tight in question(tight: tight) }
            PrimaryButton(title: "Continue", trailingImage: "arrow.right", action: onContinue).padding(.vertical, 8)
        }
        .padding(.horizontal, 20)
        .azScreen()
    }

    private func question(tight: Bool) -> some View {
        VStack(spacing: 0) {
            StepTitle(step: 1, title: "What's Your\nMain Goal?").padding(.top, tight ? 8 : 22)
            VStack(spacing: tight ? 8 : 10) {
                ForEach(options.indices, id: \.self) { i in option(i, tight: tight) }
            }
            .padding(.top, tight ? 16 : 28)
            HStack(spacing: 12) {
                DivAvatar(size: 36)
                Text("I'll build your whole plan around this.\nYou can change it any time.")
                    .font(.az(14.5)).foregroundStyle(AZColor.muted).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .padding(.top, tight ? 14 : 22)
        }
    }

    private func option(_ i: Int, tight: Bool) -> some View {
        let isOn = pick == i
        let (icon, title, subtitle) = options[i]
        return Button {
            withAnimation(.snappy(duration: 0.2)) { pick = i }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isOn ? AZColor.accent : AZColor.ink)
                    .frame(width: 46, height: 46)
                    .background(AZColor.card, in: .rect(cornerRadius: 15, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.az(16.5, .bold))
                    Text(subtitle).font(.az(13.5)).foregroundStyle(isOn ? AZColor.divMuted : AZColor.muted)
                }
                Spacer(minLength: 0)
                CheckBox(isOn: isOn)
            }
            .padding(.leading, 14)
            .padding(.trailing, 18)
            .padding(.vertical, 6)
            .frame(minHeight: tight ? 66 : 76)
            .background(isOn ? AZColor.divTint : AZColor.fill, in: .rect(cornerRadius: 24, style: .continuous))
            .overlay {
                if isOn { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(AZColor.accent, lineWidth: 2) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A rounded-square check: empty outline, or purple with a white check. Never a radio circle (D-013).
struct CheckBox: View {
    var isOn: Bool
    var size: CGFloat = 24

    var body: some View {
        RoundedRectangle(cornerRadius: size / 3, style: .continuous)
            .fill(isOn ? AZColor.accent : .clear)
            .strokeBorder(isOn ? .clear : AZColor.ghost, lineWidth: 2)
            .frame(width: size, height: size)
            .overlay {
                if isOn { Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .heavy)).foregroundStyle(.white) }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Days

/// How many days, then which: a number picks the usual days for it, and tapping a day adds or drops it (2 to 6).
struct DaysView: View {
    @Binding var weekdays: Set<Int>
    var onContinue: () -> Void = {}

    /// From the templates, so the screen shows the plan the person will get.
    private static let splits = PlanTemplate.splitNames
    private static let range = 2...6

    private var days: Int { weekdays.count }

    private func pick(count n: Int) {
        withAnimation(.snappy(duration: 0.2)) { weekdays = Set(PlanTemplate.trainingWeekdays[n] ?? []) }
    }

    /// Adds or drops a day, keeping between 2 and 6.
    private func toggle(_ weekday: Int) {
        var next = weekdays
        if next.contains(weekday) { next.remove(weekday) } else { next.insert(weekday) }
        guard Self.range.contains(next.count) else { return }
        withAnimation(.snappy(duration: 0.2)) { weekdays = next }
    }

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(progress: 0.4, trailing: "Skip", onTrailing: onContinue)
            FittedPage { tight in question(tight: tight) }
            PrimaryButton(title: "Continue", trailingImage: "arrow.right", action: onContinue).padding(.vertical, 8)
        }
        .padding(.horizontal, 20)
        .azScreen()
    }

    private func question(tight: Bool) -> some View {
        VStack(spacing: 0) {
            StepTitle(step: 2, title: "How Often Can\nYou Train?").padding(.top, tight ? 8 : 22)
            Text("\(days)")
                .font(.az(tight ? 96 : 150, .heavy)).tracking(tight ? -6 : -9).monospacedDigit()
                .contentTransition(.numericText(value: Double(days)))
                // Already huge: growing it would run into the title.
                .dynamicTypeSize(.large)
                .frame(minHeight: tight ? 96 : 150, maxHeight: tight ? 96 : 150)
                .padding(.top, tight ? 0 : 12)
            Text("Days a Week").font(.az(15.5, .semibold)).foregroundStyle(AZColor.muted).padding(.top, 6)
            HStack(spacing: 8) {
                ForEach(2...6, id: \.self) { n in
                    Button {
                        pick(count: n)
                    } label: {
                        Text("\(n)")
                            .font(.az(20, .heavy))
                            .frame(maxWidth: .infinity)
                            .frame(height: tight ? 52 : 60)
                            .foregroundStyle(n == days ? AZColor.buttonInk : AZColor.ink)
                            .background(n == days ? AZColor.button : AZColor.fill, in: .rect(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(n) days a week")
                    .accessibilityAddTraits(n == days ? .isSelected : [])
                }
            }
            .padding(.top, tight ? 12 : 24)
            splitCard.padding(.top, tight ? 14 : 26)
        }
    }

    private var splitCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                DivAvatar(size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.splits[days] ?? "").font(.az(15, .bold))
                    Text("About 50 min each. Tap the days that suit you, and if you miss one I'll move it.")
                        .font(.az(14)).foregroundStyle(AZColor.divMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 6) {
                let names = Calendar.current.weekdaySymbols
                ForEach(Array(["M", "T", "W", "T", "F", "S", "S"].enumerated()), id: \.offset) { i, letter in
                    let weekday = i + 1
                    let isOn = weekdays.contains(weekday)
                    Button {
                        toggle(weekday)
                    } label: {
                        Text(letter)
                            .font(.az(13, .bold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .foregroundStyle(isOn ? Color.white : AZColor.muted)
                            .background(isOn ? AZColor.accent : AZColor.card, in: .rect(cornerRadius: 12, style: .continuous))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    // Monday is index 1 in weekdaySymbols (Sunday first).
                    .accessibilityLabel(names[(i + 1) % 7])
                    .accessibilityValue(isOn ? "Training" : "Rest")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 16, trailing: 16))
        .background(AZColor.divTint, in: .rect(cornerRadius: 24, style: .continuous))
    }
}

// MARK: - About you

/// Units, and what the calorie floor and starting targets need: sex, age, height, weight.
struct AboutYouView: View {
    @Binding var answers: OnboardingAnswers
    var onContinue: () -> Void = {}
    @Environment(AppEnvironment.self) private var environment
    @State private var isPickingHeight = false
    @State private var health = HealthFill.idle
    @FocusState private var focus: AboutField?

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(progress: 0.6, trailing: "Skip", onTrailing: onContinue)
            // Fits without scrolling. The scroll view is here for large text, and to keep the box being typed in above the
            // keyboard.
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        StepTitle(step: 3, title: "About You")
                        choices("Units", UnitSystem.allCases, selection: answers.units, name: \.name) { answers.units = $0 }
                        choices(
                            "For Your Calorie Target", Sex.allCases, selection: answers.sex, name: { $0 == .female ? "Female" : "Male" }
                        ) {
                            answers.sex = $0
                        }
                        HairlineStack {
                            stepper(
                                "Age", minus: { answers.age = max(Targets.plausibleAge.lowerBound, answers.age - 1) },
                                plus: { answers.age = min(Targets.plausibleAge.upperBound, answers.age + 1) }
                            ) {
                                AgeField(age: $answers.age, focus: $focus)
                            }
                            stepper(
                                "Height", minus: { answers.heightCm = max(120, answers.heightCm - UnitSystem.cmPerInch) },
                                plus: { answers.heightCm = min(230, answers.heightCm + UnitSystem.cmPerInch) }
                            ) {
                                Button {
                                    focus = nil
                                    isPickingHeight = true
                                } label: {
                                    Text(answers.units.height(answers.heightCm)).stepperValueBox()
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Height, \(answers.units.height(answers.heightCm))")
                                .accessibilityHint("Opens a picker")
                            }
                            stepper(
                                "Weight", minus: { answers.weightKg = max(35, answers.weightKg - weightStep) },
                                plus: { answers.weightKg = min(250, answers.weightKg + weightStep) }
                            ) {
                                BodyWeightField(kg: $answers.weightKg, units: answers.units, focus: $focus)
                            } detail: {
                                healthControl
                            }
                        }
                        if let note = healthNote {
                            Text(note)
                                .font(.az(13.5)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 4)
                                .padding(.top, -8)
                        }
                        HStack(spacing: 12) {
                            DivAvatar(size: 36)
                            Text("I use these for your first calorie target and the floor I'll never go below.")
                                .font(.az(14.5)).foregroundStyle(AZColor.muted).lineSpacing(1.5).fixedSize(
                                    horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 4)
                        .id("note")
                    }
                    .padding(.top, 22)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                // Clear of the Done button, which floats above the keyboard.
                .contentMargins(.bottom, focus == nil ? 0 : 64, for: .scrollContent)
                .task(id: focus) {
                    guard focus != nil else { return }
                    // Once the keyboard is up and the page has shrunk, show the note, and so every row above it.
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    withAnimation(.snappy(duration: 0.2)) { scroll.scrollTo("note", anchor: .bottom) }
                }
            }
            // While typing, Done is the way on: both don't fit above the keyboard.
            if focus == nil {
                PrimaryButton(title: "Continue", trailingImage: "arrow.right", action: onContinue).padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 20)
        .azScreen()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }.font(.az(16, .bold))
            }
        }
        .sheet(isPresented: $isPickingHeight) {
            HeightPicker(cm: $answers.heightCm)
                .presentationDetents([.height(320)])
        }
    }

    // MARK: Apple Health

    /// Reading the latest weight from Apple Health, for the Weight row.
    private enum HealthFill: Equatable { case idle, reading, nothing, failed }

    /// The weight shows Health's reading, as Health gave it.
    private var isFromHealth: Bool {
        guard let reading = answers.healthWeighIn else { return false }
        return !OnboardingWeighIn.plan(weightKg: answers.weightKg, health: reading, units: answers.units).savesAtStart
    }

    /// Under "Weight": a way to fill it from Health, hidden while it shows Health's reading and on a device without Health.
    @ViewBuilder
    private var healthControl: some View {
        if environment.health.isAvailable && !isFromHealth {
            if health == .reading {
                Text("Reading Health").font(.az(13, .semibold)).foregroundStyle(AZColor.muted).frame(minHeight: 26)
            } else {
                Button(action: readHealth) {
                    HStack(spacing: 4) {
                        Image(systemName: "heart.fill").font(.system(size: 11, weight: .semibold))
                        Text("Use Apple Health").font(.az(13, .semibold))
                    }
                    .foregroundStyle(AZColor.accent)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(minHeight: 26).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Use Apple Health")
                .accessibilityHint("Fills in your weight from Apple Health")
            }
        }
    }

    /// Where the weight came from, or why Health didn't fill it.
    private var healthNote: String? {
        if isFromHealth, let reading = answers.healthWeighIn {
            return "From Apple Health, weighed \(Self.date(reading.at)). You can change it."
        }
        switch health {
        case .nothing: return "Apple Health has no weight to share. Type yours in."
        case .failed: return "Couldn't reach Apple Health. Type your weight in."
        case .idle, .reading: return nil
        }
    }

    private func readHealth() {
        focus = nil
        health = .reading
        Task {
            do {
                let reading = try await environment.health.latestWeight()
                answers.healthAsked = true
                answers.healthWeighIn = reading
                if let reading { answers.weightKg = reading.kg }
                withAnimation(.snappy(duration: 0.2)) { health = reading == nil ? .nothing : .idle }
            } catch {
                withAnimation(.snappy(duration: 0.2)) { health = .failed }
            }
        }
    }

    /// "Nov 30", with the year when it isn't this one.
    private static func date(_ date: Date) -> String {
        let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        return thisYear
            ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    /// One pound, or half a kilogram.
    private var weightStep: Double {
        answers.units.bodyWeight == .kg ? 0.5 : 1 / UnitSystem.poundsPerKg
    }

    private func choices<T: Hashable>(
        _ title: String, _ options: [T], selection: T?, name: @escaping (T) -> String, choose: @escaping (T) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: title).padding(.horizontal, 4)
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let isOn = option == selection
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { choose(option) }
                    } label: {
                        Text(name(option))
                            .font(.az(15, .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .foregroundStyle(isOn ? AZColor.buttonInk : AZColor.ink)
                            .background(isOn ? AZColor.button : AZColor.fill, in: .rect(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    private func stepper<Value: View, Detail: View>(
        _ title: String, minus: @escaping () -> Void, plus: @escaping () -> Void, @ViewBuilder value: () -> Value,
        @ViewBuilder detail: () -> Detail = { EmptyView() }
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.az(15.5, .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                detail()
            }
            Spacer(minLength: 8)
            IconButton(systemImage: "minus", label: "Less \(title.lowercased())", size: 40) {
                focus = nil
                minus()
            }
            value()
            IconButton(systemImage: "plus", label: "More \(title.lowercased())", size: 40) {
                focus = nil
                plus()
            }
        }
        .frame(minHeight: 54)
    }
}

// MARK: - Connect

struct ConnectView: View {
    @Environment(AppEnvironment.self) private var environment
    var onFinish: () -> Void = {}
    /// How much room the page has between the header and the button.
    @State private var room: CGFloat = 700

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(progress: 1, trailing: "5 / 5", trailingIsLink: false)
            // One layout in a scroll view that stays put when everything fits: swapping layouts would reset the pairing
            // panel's message.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    StepTitle(step: 5, title: "Connect Div").padding(.top, room >= 560 ? 22 : 8)
                    Text("Div runs on your Claude or ChatGPT plan through AZfit Bridge, a free Mac app. No extra AI bill.")
                        .font(.az(15.5)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4).padding(.top, 6)

                    // A small phone has no room for the picture next to the pairing steps.
                    if room >= 560 || environment.bridge.code != nil { devices.padding(.top, 14) }

                    MacPairingPanel().padding(.top, 10)

                    HStack(spacing: 8) {
                        Image(systemName: "lock").font(.system(size: 13, weight: .semibold)).foregroundStyle(AZColor.faint)
                        Text("Your logs and photos stay on your Mac.").font(.az(13.5)).foregroundStyle(AZColor.muted)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 10)
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                room = $0
            }
            PrimaryButton(
                title: environment.bridge.code == nil ? "Skip for Now" : "Start Training", trailingImage: "arrow.right",
                style: environment.bridge.code == nil ? .soft : .dark, action: onFinish
            )
            .padding(.vertical, 8)
        }
        .padding(.horizontal, 20)
        .azScreen()
    }

    private var devices: some View {
        HStack(alignment: .top, spacing: 0) {
            device("iphone", "This iPhone")
            HStack(spacing: 0) {
                DashedLink()
                DivAvatar(size: 36)
                DashedLink()
            }
            .frame(height: 60)
            device("laptopcomputer", environment.bridge.bridgeName ?? "Your Mac")
        }
        .padding(.horizontal, 24)
    }

    private func device(_ systemImage: String, _ name: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 24, weight: .regular))
                .frame(width: 60, height: 60)
                .background(AZColor.fill, in: .rect(cornerRadius: 20, style: .continuous))
            Text(name).font(.az(13, .semibold)).fixedSize()
        }
        .frame(width: 76)
    }

    private struct DashedLink: View {
        var body: some View {
            Line()
                .stroke(AZColor.accentSoft, style: StrokeStyle(lineWidth: 2, lineCap: .butt, dash: [6, 6]))
                .frame(height: 2)
                .padding(.horizontal, 8)
        }

        nonisolated struct Line: Shape {
            func path(in rect: CGRect) -> Path {
                Path { p in
                    p.move(to: CGPoint(x: rect.minX, y: rect.midY))
                    p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                }
            }
        }
    }
}

#Preview("Welcome") { WelcomeView() }
#Preview("Goal") { NavigationStack { GoalView(pick: .constant(0)) } }
#Preview("Days") { NavigationStack { DaysView(weekdays: .constant([1, 2, 4, 6])) } }
#Preview("About you") {
    NavigationStack { AboutYouView(answers: .constant(OnboardingAnswers())) }.environment(AppEnvironment.preview())
}
#Preview("Target") { NavigationStack { TargetStepView(answers: .constant(OnboardingAnswers())) } }
#Preview("Connect") { NavigationStack { ConnectView() }.environment(AppEnvironment.preview()) }
