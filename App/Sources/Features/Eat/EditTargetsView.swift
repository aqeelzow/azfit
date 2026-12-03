import AZMath
import AZModel
import AZStore
import SwiftUI

/// Changing your own targets: calories, macros (in grams, or as shares of calories), water and micronutrient goals.
/// In grams the carbs can be typed too, and the macros must add up to the calories. Saving tells Div, which asks why
/// (when you didn't say) and gives its read. It's your call: Div advises, it doesn't change it back.
struct EditTargetsView: View {
    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @State private var asPercent = false
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var proteinPct = ""
    @State private var carbsPct = ""
    @State private var fatPct = ""
    @State private var water = ""
    @State private var reason = ""
    @State private var microDraft: [String: Double] = [:]
    @State private var showMicro = false
    @State private var problems: [String] = []
    @State private var before: DailyTargets?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case kcal, protein, carbs, fat, proteinPct, carbsPct, fatPct, water, reason }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Change Targets") {
                BackButton()
            } trailing: {
                Color.clear.frame(width: 44, height: 44)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 6) {
                        Chip(title: "Grams", isOn: !asPercent) { asPercent = false }
                        Chip(title: "Percent", isOn: asPercent) {
                            if !asPercent { fillPercents() }
                            asPercent = true
                        }
                    }
                    entry("Calories", unit: "kcal", text: $kcal, field: .kcal)
                    if asPercent { percentFields } else { gramFields }
                    entry("Water", unit: "L", text: $water, field: .water)
                    micronutrientRow

                    VStack(alignment: .leading, spacing: 7) {
                        SectionLabel(text: "Why the Change? (Optional)")
                        TextField(
                            "", text: $reason,
                            prompt: Text("Cutting for a wedding, more training, feeling flat").foregroundStyle(AZColor.faint),
                            axis: .vertical
                        )
                        .font(.az(16, .medium))
                        .lineLimit(2...4)
                        .focused($focus, equals: .reason)
                        .padding(14)
                        .background(AZColor.fill, in: .rect(cornerRadius: 16, style: .continuous))
                    }

                    ForEach(problems, id: \.self) { problem in
                        Text(problem).font(.az(14)).foregroundStyle(AZColor.lagging).fixedSize(horizontal: false, vertical: true)
                    }

                    Text(
                        environment.bridge.isReady
                            ? "Div will look at the change in chat and tell you what it thinks."
                            : "Your Mac isn't connected, so Div can't weigh in on this right now."
                    )
                    .font(.az(13.5)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: "Save Targets") { save() }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.bottom, 8)
                .background(AZColor.background)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }.font(.az(16, .bold))
            }
        }
        .sheet(isPresented: $showMicro) {
            MicroGoalsView(goals: $microDraft)
        }
        .azScreen()
        .onAppear(perform: fill)
    }

    // MARK: Gram fields

    private var gramFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                entry("Protein", unit: "g", text: $protein, field: .protein, grams: percentOfKcal(Int(protein), perGram: 4))
                entry("Fat", unit: "g", text: $fat, field: .fat, grams: percentOfKcal(Int(fat), perGram: 9))
            }
            entry(
                "Carbs", unit: "g", text: $carbs, field: .carbs, prompt: carbsLeft.map { "\($0) left" } ?? "auto",
                grams: percentOfKcal(Int(carbs) ?? carbsLeft, perGram: 4))
            gramCheck
        }
    }

    /// "28% of calories" under a gram field, so grams and percents can be read side by side.
    private func percentOfKcal(_ grams: Int?, perGram: Int) -> String? {
        guard let grams, let kcal = Int(kcal), kcal > 0 else { return nil }
        return "\(Int((Double(grams * perGram) / Double(kcal) * 100).rounded()))% of Calories"
    }

    /// The calories carbs would take if left blank, in grams.
    private var carbsLeft: Int? {
        guard let kcal = Int(kcal), let p = Int(protein), let f = Int(fat) else { return nil }
        return max(0, (kcal - p * 4 - f * 9) / 4)
    }

    /// Whether the typed macros add up to the calories. Carbs left blank fill what's left, so they always do.
    @ViewBuilder private var gramCheck: some View {
        if let kcalValue = Int(kcal), let p = Int(protein), let f = Int(fat), let c = Int(carbs) {
            let plan = Targets.MacroPlan(proteinG: p, carbsG: c, fatG: f)
            switch Targets.fit(plan, kcal: kcalValue) {
            case .adds:
                Text("Protein, carbs and fat add up to \(plan.kcal.grouped) kcal, matching your target.")
                    .font(.az(13.5)).foregroundStyle(AZColor.muted)
            case .over(let by):
                Text("They add up to \(plan.kcal.grouped) kcal, \(by.grouped) more than your target. Change one of them.")
                    .font(.az(13.5)).foregroundStyle(AZColor.lagging)
            case .short(let by):
                Text("They add up to \(plan.kcal.grouped) kcal, \(by.grouped) less than your target. Change one of them.")
                    .font(.az(13.5)).foregroundStyle(AZColor.lagging)
            }
        } else if let left = carbsLeft {
            Text("Carbs fill what's left: \(left) g.").font(.az(13.5)).foregroundStyle(AZColor.muted)
        }
    }

    // MARK: Percent fields

    private var percentFields: some View {
        let split = percentSplit
        let plan = split.flatMap { s in Int(kcal).map { Targets.percentPlan(kcal: $0, s) } }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                entry("Protein", unit: "%", text: $proteinPct, field: .proteinPct, grams: plan.map { "\($0.proteinG) g" })
                entry("Carbs", unit: "%", text: $carbsPct, field: .carbsPct, grams: plan.map { "\($0.carbsG) g" })
                entry("Fat", unit: "%", text: $fatPct, field: .fatPct, grams: plan.map { "\($0.fatG) g" })
            }
            let sum = (Int(proteinPct) ?? 0) + (Int(carbsPct) ?? 0) + (Int(fatPct) ?? 0)
            Text(sum == 100 ? "Adds up to 100%." : "Adds up to \(sum)%. It needs to be 100%.")
                .font(.az(13.5)).foregroundStyle(sum == 100 ? AZColor.muted : AZColor.lagging)
        }
    }

    private var percentSplit: MacroSplit? {
        guard let p = Int(proteinPct), let c = Int(carbsPct), let f = Int(fatPct) else { return nil }
        return MacroSplit(protein: p, carbs: c, fat: f)
    }

    // MARK: Micronutrients

    private var micronutrientRow: some View {
        let changed = microDraft.count
        return Button {
            showMicro = true
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Micronutrient Goals").font(.az(15.5, .bold))
                    Text(changed == 0 ? "All at the daily values" : "\(changed) changed from the daily values")
                        .font(.az(13)).foregroundStyle(AZColor.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(AZColor.faint)
            }
            .padding(.horizontal, 16)
            .frame(height: 60)
            .background(AZColor.fill, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: Shared

    private func entry(
        _ label: String, unit: String, text: Binding<String>, field: Field, prompt: String = "0", grams: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(text: label)
            HStack(spacing: 6) {
                TextField("", text: text, prompt: Text(prompt).foregroundStyle(AZColor.faint))
                    .keyboardType(.decimalPad)
                    .font(.az(18, .heavy))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .focused($focus, equals: field)
                    .onChange(of: text.wrappedValue) { problems = [] }
                Text(unit).font(.az(15, .bold)).foregroundStyle(AZColor.muted)
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
            .background(AZColor.fill, in: .rect(cornerRadius: 16, style: .continuous))
            if let grams {
                Text(grams).font(.az(12.5)).foregroundStyle(AZColor.muted).padding(.leading, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fill() {
        guard before == nil, let current = try? environment.store.dailyTargets(on: environment.today) else { return }
        before = current
        let raw = try? environment.store.target(on: environment.today)
        kcal = "\(current.kcal)"
        if let split = current.macroPercent {
            asPercent = true
            proteinPct = "\(split.protein)"
            carbsPct = "\(split.carbs)"
            fatPct = "\(split.fat)"
        } else {
            protein = current.proteinG.map { "\($0)" } ?? ""
            fat = current.fatG.map { "\($0)" } ?? ""
            // Carbs stay blank (what's left) unless the person typed them before.
            carbs = raw?.carbsG.map { "\($0)" } ?? ""
            fillPercents()
        }
        water = Self.litres(current.waterMl)
        microDraft = raw?.microGoals ?? [:]
    }

    /// The percent fields start at the split the gram fields make now, so switching to Percent needs no guessing.
    private func fillPercents() {
        guard let split = Targets.split(kcal: Int(kcal) ?? 0, proteinG: Int(protein), carbsG: Int(carbs), fatG: Int(fat))
        else { return }
        proteinPct = "\(split.protein)"
        carbsPct = "\(split.carbs)"
        fatPct = "\(split.fat)"
    }

    private func save() {
        guard let kcalValue = Int(kcal), let litres = Double(water.replacingOccurrences(of: ",", with: ".")) else {
            problems = ["Enter the calories and the water."]
            return
        }
        let macros: MacroEntry
        if asPercent {
            guard let split = percentSplit else {
                problems = ["Enter the three percents."]
                return
            }
            macros = .percent(split)
        } else {
            guard let p = Int(protein), let f = Int(fat) else {
                problems = ["Enter protein and fat in grams."]
                return
            }
            macros = .grams(protein: p, carbs: Int(carbs), fat: f)
        }
        do {
            try environment.store.setOwnTargets(
                today: environment.today, kcal: kcalValue, macros: macros, waterMl: Int((litres * 1000).rounded()),
                microGoals: microDraft)
        } catch let problem as TargetProblem {
            problems = problem.problems
            return
        } catch {
            problems = ["Couldn't save them: \(error.localizedDescription)"]
            return
        }
        environment.changed()
        let after = try? environment.store.dailyTargets(on: environment.today)
        guard environment.bridge.isReady, let message = message(after) else {
            router.pop()
            return
        }
        // Div's take, in chat. The message is the person's own words about what they did.
        router.replaceTop(with: .chat)
        Task { await environment.chat.send(message) }
    }

    /// "I changed my daily targets myself: calories 2,300 to 2,100 kcal, ... Why: .... What do you think?"
    private func message(_ after: DailyTargets?) -> String? {
        guard let before, let after else { return nil }
        var parts: [String] = []
        func add(_ name: String, _ old: Int?, _ new: Int?, _ unit: String) {
            guard old != new, let new else { return }
            parts.append(old.map { "\(name) \($0.grouped) to \(new.grouped) \(unit)" } ?? "\(name) to \(new.grouped) \(unit)")
        }
        add("calories", before.kcal, after.kcal, "kcal")
        add("protein", before.proteinG, after.proteinG, "g")
        add("carbs", before.carbsG, after.carbsG, "g")
        add("fat", before.fatG, after.fatG, "g")
        if before.waterMl != after.waterMl {
            parts.append("water \(Self.litres(before.waterMl)) to \(Self.litres(after.waterMl)) L")
        }
        let microsChanged = before.microGoals != after.microGoals
        if microsChanged { parts.append("micronutrient goals") }
        guard !parts.isEmpty else { return nil }
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return "I changed my daily targets myself: \(parts.joined(separator: ", ")). "
            + (why.isEmpty ? "I haven't said why yet. " : "Why: \(why). ") + "What do you think?"
    }

    /// 2.75, 3
    static func litres(_ ml: Int) -> String {
        let l = Double(ml) / 1000
        return l.rounded() == l ? "\(Int(l))" : String(format: "%g", (l * 100).rounded() / 100)
    }
}

#Preview {
    NavigationStack { EditTargetsView() }.environment(Router()).environment(AppEnvironment.preview())
}
