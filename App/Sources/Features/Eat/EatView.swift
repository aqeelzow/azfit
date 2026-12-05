import AZMath
import AZModel
import AZStore
import Charts
import SwiftUI
import UserNotifications

/// Eat: calories left against the target, macros as bars, water, today's food by meal (each with its own add
/// button), and the day's micronutrients.
/// Design: design/source/src/Eat.html
struct EatView: View {
    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @State private var allMicros = false
    /// Days back from today: 0 is today, -1 yesterday. The page being shown.
    @State private var page = 0
    @State private var isPickingDay = false
    @State private var editingWater: WaterDay?
    @State private var isManagingSupplements = false
    /// The meal row swiped open, the meal being edited, and the one just removed (for the Undo toast).
    @State private var openMeal: UUID?
    @State private var editing: Meal?
    @State private var removed: Meal?
    @State private var breakdown: MealBreakdownPayload?
    @State private var coverageSheet: CoveragePayload?
    @State private var caffeineSheet: CaffeinePayload?

    /// How far back the pages go.
    private static let daysBack = 365

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, AZSpacing.gutter).padding(.top, 12).padding(.bottom, 10)
            // Swiping pages through the days. Only the shown day and its neighbors are built.
            TabView(selection: $page) {
                ForEach(-Self.daysBack...0, id: \.self) { offset in
                    Group {
                        if abs(offset - page) <= 1 { dayPage(day(offset)) } else { Color.clear }
                    }
                    .tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // The pager keeps the height it had while a pushed screen showed the keyboard, cutting the day off halfway.
            // Eat has no text fields of its own, so the keyboard never needs to resize it.
            .ignoresSafeArea(.keyboard)
        }
        .ignoresSafeArea(.keyboard)
        .onAppear { page = offset(of: environment.eatDay ?? environment.today) }
        .onChange(of: page) { _, new in environment.eatDay = new == 0 ? nil : day(new) }
        .sheet(isPresented: $isPickingDay) { dayPicker }
        .sheet(item: $editingWater) { water in
            WaterEditSheet(water: water) { edit in
                try environment.store.editWater(edit, on: water.day, at: environment.logTime())
                environment.changed()
            }
        }
        .sheet(isPresented: $isManagingSupplements) {
            SupplementsSheet { environment.changed() }
                .environment(environment)
        }
        .sheet(item: $editing) { meal in
            MealEditSheet(meal: meal) { updated in
                change { try $0.updateMeal(updated) }
            }
        }
        .sheet(item: $breakdown) { MealBreakdownSheet(payload: $0) }
        .sheet(item: $coverageSheet) { payload in
            CoverageSheet(payload: payload) { meal in
                coverageSheet = nil
                // Let this sheet finish closing before the edit sheet opens.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { editing = meal }
            }
        }
        .sheet(item: $caffeineSheet) { CaffeineSheet(payload: $0) }
        .overlay(alignment: .bottom) { undoToast }
    }

    private func day(_ offset: Int) -> String { Day.adding(offset, to: environment.today) }

    private func offset(of day: String) -> Int {
        guard let date = Day.date(day), let today = Day.date(environment.today) else { return 0 }
        let days = Calendar.current.dateComponents([.day], from: today, to: date).day ?? 0
        return min(0, max(-Self.daysBack, days))
    }

    private func go(to offset: Int) {
        withAnimation(.snappy(duration: 0.25)) { page = min(0, max(-Self.daysBack, offset)) }
    }

    private var header: some View {
        let selected = day(page)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                LargeTitle(caption: AppEnvironment.caption(selected), title: "Eat")
                Spacer()
                IconButton(systemImage: "target", label: "Calorie Target") { router.push(.calorieTarget) }
            }
            HStack(spacing: 6) {
                IconButton(systemImage: "chevron.left", label: "Previous Day", size: 36, background: AZColor.fill) { go(to: page - 1) }
                    .disabled(page <= -Self.daysBack)
                Button {
                    isPickingDay = true
                } label: {
                    HStack(spacing: 6) {
                        Text(Day.label(selected, today: environment.today)).font(.az(15, .bold))
                        Image(systemName: "calendar").font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 14).frame(height: 36)
                    .background(AZColor.fill, in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Pick a Day, \(Day.label(selected, today: environment.today))")
                IconButton(systemImage: "chevron.right", label: "Next Day", size: 36, background: AZColor.fill) { go(to: page + 1) }
                    .disabled(page >= 0)
                    .opacity(page >= 0 ? 0.4 : 1)
                Spacer()
                if page != 0 {
                    PillButton(title: "Back to Today", style: .fill) { go(to: 0) }
                }
            }
        }
    }

    private var dayPicker: some View {
        let today = Day.date(environment.today) ?? .now
        let earliest = Day.date(day(-Self.daysBack)) ?? today
        return NavigationStack {
            DatePicker(
                "Day", selection: Binding(get: { Day.date(day(page)) ?? today }, set: { go(to: offset(of: Day.string($0))) }),
                in: earliest...today, displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .padding(.horizontal, 12)
            .navigationTitle("Pick a Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { isPickingDay = false } } }
        }
        .presentationDetents([.medium])
    }

    private func dayPage(_ day: String) -> some View {
        let food = try? environment.store.food(on: day)
        let isToday = day == environment.today
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                summary(food, day: day)
                water(food, day: day).padding(.top, 12)
                supplements(day: day).padding(.top, 12)
                let meals = food?.meals ?? []
                ForEach(Meal.Slot.allCases) { slot in
                    section(slot, meals.filter { $0.mealSlot == slot }, day: day, food: food).padding(.top, 22)
                }
                dayDone(food, day: day, isToday: isToday).padding(.top, 26)
                micronutrients(food, day: day, isToday: isToday).padding(.top, 30)
            }
            .padding(.horizontal, AZSpacing.gutter)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        // The page fades out softly under the day buttons instead of being cut off against them.
        .scrollEdgeEffectStyle(.soft, for: .top)
    }

    private func summary(_ food: FoodSummary?, day: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(food?.leftKcal?.grouped ?? "-").font(.az(52, .heavy)).tracking(-2).monospacedDigit()
            Button {
                router.push(.calorieTarget)
            } label: {
                HStack(spacing: 4) {
                    if let target = food?.targetKcal {
                        Text("kcal Left of").foregroundStyle(AZColor.divMuted)
                        Text(target.grouped).fontWeight(.bold).monospacedDigit()
                        if food?.targetByDiv == true { DivMark().padding(.leading, 1) }
                    } else {
                        Text("No calorie target yet").foregroundStyle(AZColor.divMuted)
                    }
                }
                .font(.az(15))
            }
            .buttonStyle(.plain)
            GeometryReader { geo in
                HStack(spacing: 3) {
                    Capsule().fill(AZColor.accent).frame(width: (geo.size.width - 3) * (food?.fraction ?? 0))
                    Capsule().fill(AZColor.card)
                }
            }
            .frame(height: 10)
            .padding(.top, 16)
            Spacer(minLength: 16)
            HStack(spacing: 18) {
                MacroColumn(name: "Protein", value: food?.eaten.protein ?? 0, target: food?.targets?.protein, color: AZColor.protein)
                MacroColumn(name: "Carbs", value: food?.eaten.carbs ?? 0, target: food?.targets?.carbs, color: AZColor.carbs)
                MacroColumn(name: "Fat", value: food?.eaten.fat ?? 0, target: food?.targets?.fat, color: AZColor.fat)
            }
        }
        .padding(EdgeInsets(top: 22, leading: 22, bottom: 20, trailing: 22))
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 234)
        .background(AZColor.divTint, in: .rect(cornerRadius: 32, style: .continuous))
    }

    // MARK: Water

    private func water(_ food: FoodSummary?, day: String) -> some View {
        let ml = food?.waterMl ?? 0
        let goal = max(food?.waterGoalMl ?? 2000, 1)
        let summary = WaterSummary(ml: ml, goal: goal)
        return ZStack(alignment: .trailing) {
            Button {
                editingWater = WaterDay(day: day, ml: ml, goal: goal)
            } label: {
                summary
                    .padding(.trailing, 2 * (40 + 14))
                    .padding(16)
                    .background(AZColor.fill, in: .rect(cornerRadius: 24, style: .continuous))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Water, \(summary.amounts) litres")
            .accessibilityHint("Double tap to edit.")
            HStack(spacing: 14) {
                IconButton(systemImage: "minus", label: "Take Back a Glass", size: 40, background: AZColor.card) {
                    change { try $0.removeLastWater(on: day) }
                }
                .disabled(ml <= 0)
                .opacity(ml <= 0 ? 0.4 : 1)
                IconButton(systemImage: "plus", label: "Add a Glass of Water", size: 40, background: AZColor.water, foreground: .white) {
                    change { try $0.logWater(day: day, at: environment.logTime()) }
                }
            }
            .padding(.trailing, 16)
        }
    }

    // MARK: Supplements

    @ViewBuilder private func supplements(day: String) -> some View {
        let due = (try? environment.store.supplementsDue(on: day)) ?? []
        let any = !due.isEmpty || !((try? environment.store.supplements()) ?? []).isEmpty
        if !any {
            Button {
                isManagingSupplements = true
            } label: {
                HStack {
                    Image(systemName: "plus").font(.az(14, .bold))
                    Text("Add Supplements").font(.az(15, .semibold))
                    Spacer()
                }
                .foregroundStyle(AZColor.muted)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .background(AZColor.fill, in: .rect(cornerRadius: 24, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Supplements").font(.az(16, .bold))
                    Spacer()
                    Button("Manage") { isManagingSupplements = true }
                        .font(.az(14.5, .bold)).foregroundStyle(AZColor.accent)
                        .frame(minHeight: 44)
                }
                if due.isEmpty {
                    Text("Nothing due this day").font(.az(14)).foregroundStyle(AZColor.muted).padding(.bottom, 6)
                }
                ForEach(due, id: \.supplement.id) { item in
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        change { try $0.setTaken(item.supplement.id, day: day, taken: !item.taken, at: environment.logTime()) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.taken ? "checkmark.square.fill" : "square")
                                .font(.system(size: 24))
                                .foregroundStyle(item.taken ? AZColor.accent : AZColor.ghost)
                            Text(item.supplement.name).font(.az(16, .semibold)).foregroundStyle(AZColor.ink)
                            Spacer()
                            Text(item.supplement.amountText).font(.az(14.5)).foregroundStyle(AZColor.muted).monospacedDigit()
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.supplement.name), \(item.supplement.amountText)")
                    .accessibilityValue(item.taken ? "Taken" : "Not taken")
                    .accessibilityAddTraits(.isButton)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AZColor.fill, in: .rect(cornerRadius: 24, style: .continuous))
        }
    }

    // MARK: Complete day

    /// "That's Everything": only days marked complete count in Div's weekly calorie check, since a partly logged day
    /// would look like eating less.
    private func dayDone(_ food: FoodSummary?, day: String, isToday: Bool) -> some View {
        let done = food?.dayComplete == true
        return HStack(spacing: 12) {
            Image(systemName: done ? "checkmark" : "list.bullet")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(done ? AZColor.accent : AZColor.muted)
                .frame(width: 36, height: 36)
                .background(AZColor.card, in: .rect(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(
                    done
                        ? "\(isToday ? "Today's" : "This day's") log is complete"
                        : isToday ? "Logged everything today?" : "Logged everything this day?"
                ).font(.az(15.5, .bold))
                Text(done ? "It counts in Div's weekly calorie check" : "Only complete days count in Div's calorie check")
                    .font(.az(13)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if done {
                PillButton(title: "Undo", style: .card) { change { try $0.setDayComplete(day, nil) } }
            } else {
                PillButton(title: "That's Everything", style: .dark) { change { try $0.setDayComplete(day, true) } }
            }
        }
        .padding(14)
        .background(AZColor.fill, in: .rect(cornerRadius: 22, style: .continuous))
    }

    // MARK: Micronutrients

    private func micronutrients(_ food: FoodSummary?, day: String, isToday: Bool) -> some View {
        let micros = food?.micros ?? [:]
        let goals = food?.microGoals ?? [:]
        let meals = food?.meals ?? []
        let coverage = MealMath.coverage(meals: meals, supplements: food?.takenSupplements.map(\.supplement) ?? [])
        let shown = allMicros ? Micronutrient.allCases : Micronutrient.defaultList(including: micros)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("Micronutrients").font(.az(19, .heavy))
                Spacer()
                if let note = coverage.note {
                    Button {
                        coverageSheet = CoveragePayload(day: day, dayLabel: Day.label(day, today: environment.today), coverage: coverage)
                    } label: {
                        HStack(spacing: 4) {
                            Text(note).font(.az(14, .semibold))
                            Image(systemName: "info.circle").font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(AZColor.muted)
                        .frame(minHeight: 44, alignment: .trailing)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Micronutrient sources, \(note)")
                    .accessibilityHint("Shows which foods and supplements are not counted, and why")
                }
            }
            if coverage.foods > 0 && coverage.foodGaps.count > 0 {
                Text("Only foods from search, a barcode or the database carry these. Quick add and photo meals don't.")
                    .font(.az(13.5)).foregroundStyle(AZColor.muted).padding(.top, 4)
            }
            VStack(spacing: 14) {
                ForEach(shown) { micro in
                    if micro == .caffeine {
                        caffeineRow(food, day: day, isToday: isToday)
                    } else {
                        MicroRow(micro: micro, amount: micros[micro.rawValue] ?? 0, goal: goals[micro] ?? micro.dailyValue)
                    }
                }
            }
            .padding(.top, 14)
            Button(allMicros ? "Show Fewer" : "Show All \(Micronutrient.allCases.count)") {
                withAnimation(.snappy(duration: 0.2)) { allMicros.toggle() }
            }
            .font(.az(14.5, .bold))
            .foregroundStyle(AZColor.accent)
            .padding(.top, 14)
        }
    }

    /// The caffeine row: a button to the chart sheet, and on today how much is still in the body (updated each minute).
    private func caffeineRow(_ food: FoodSummary?, day: String, isToday: Bool) -> some View {
        let micros = food?.micros ?? [:]
        let goal = food?.microGoals[.caffeine] ?? Micronutrient.caffeine.dailyValue
        let meals = food?.meals ?? []
        let taken = food?.takenSupplements ?? []
        let total = micros[Micronutrient.caffeine.rawValue] ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                let yesterday = try? environment.store.food(on: Day.adding(-1, to: day))
                let carry =
                    yesterday.map { CaffeineMath.status(meals: $0.meals, supplements: $0.takenSupplements, now: .now).intakes } ?? []
                caffeineSheet = CaffeinePayload(
                    day: day, dayLabel: Day.label(day, today: environment.today), isToday: isToday, totalMg: total, goalMg: goal,
                    meals: meals, supplements: taken, carryIn: carry)
            } label: {
                HStack(spacing: 8) {
                    MicroRow(micro: .caffeine, amount: total, goal: goal)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(AZColor.faint)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Caffeine, \(MicroRow.amount(total)) of \(MicroRow.amount(goal)) milligrams")
            .accessibilityHint("Shows the caffeine in your body across the day")
            if isToday && total > 0 {
                TimelineView(.everyMinute) { context in
                    let status = CaffeineMath.status(meals: meals, supplements: taken, now: context.date)
                    if let line = status.line(time: { $0.formatted(date: .omitted, time: .shortened) }) {
                        Text(line).font(.az(13.5)).foregroundStyle(AZColor.muted)
                    }
                }
            }
        }
    }

    // MARK: Meals

    private func section(_ slot: Meal.Slot, _ meals: [Meal], day: String, food: FoodSummary?) -> some View {
        let kcal = Int(meals.reduce(0) { $0 + $1.kcal }.rounded())
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                if meals.isEmpty {
                    Text(slot.title).font(.az(19, .heavy))
                    Spacer()
                } else {
                    Button {
                        breakdown = MealBreakdownPayload(
                            slot: slot, meals: meals, dayLabel: Day.label(day, today: environment.today), food: food)
                    } label: {
                        HStack(spacing: 10) {
                            Text(slot.title).font(.az(19, .heavy))
                            Text("\(kcal.grouped) kcal").font(.az(14.5, .semibold)).foregroundStyle(AZColor.muted).monospacedDigit()
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(AZColor.faint)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(slot.title) breakdown")
                }
                PillButton(title: "Add", systemImage: "plus", style: .fill) {
                    environment.eatDay = day == environment.today ? nil : day
                    router.push(.addFood(slot))
                }
                .accessibilityLabel("Add food to \(slot.title)")
            }
            if !meals.isEmpty {
                HairlineStack {
                    ForEach(meals) { meal($0, day: day) }
                }
                .padding(.top, 4)
            }
        }
    }

    private func meal(_ meal: Meal, day: String) -> some View {
        let detail = meal.detail { $0.formatted(date: .omitted, time: .shortened) }
        return HStack(spacing: 14) {
            IconTile(systemImage: icon(meal.source), size: 48, foreground: AZColor.muted, background: AZColor.fill)
            VStack(alignment: .leading, spacing: 1) {
                Text(meal.displayName).font(.az(16, .bold)).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.az(14)).foregroundStyle(AZColor.muted) }
            }
            Spacer(minLength: 0)
            Text(Int(meal.kcal.rounded()).grouped).font(.az(16, .bold)).monospacedDigit()
        }
        .frame(minHeight: 64)
        .contentShape(.rect)
        .onTapGesture {
            if openMeal != nil { withAnimation(.snappy(duration: 0.25)) { openMeal = nil } } else { editing = meal }
        }
        .swipeActions(
            id: meal.id, openID: $openMeal,
            [
                SwipeAction(title: "Edit", systemImage: "pencil") { editing = meal },
                SwipeAction(title: "Delete", systemImage: "trash", destructive: true) { remove(meal) },
            ]
        )
        .contextMenu {
            Button("Log Again", systemImage: "arrow.clockwise") {
                change { _ in try environment.logMeal(meal.again(day: day, at: environment.logTime(), slot: meal.mealSlot)) }
            }
            Menu("Move To", systemImage: "arrow.right") {
                ForEach(Meal.Slot.allCases.filter { $0 != meal.mealSlot }) { slot in
                    Button(slot.title) { change { try $0.moveMeal(meal.id, to: slot) } }
                }
            }
            Button("Remove", systemImage: "trash", role: .destructive) { remove(meal) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Log Again") {
            change { _ in try environment.logMeal(meal.again(day: day, at: environment.logTime(), slot: meal.mealSlot)) }
        }
    }

    /// Takes the meal out of the totals (the row stays, marked removed) and offers Undo.
    private func remove(_ meal: Meal) {
        change { try $0.removeMeal(meal.id) }
        withAnimation(.snappy(duration: 0.2)) { removed = meal }
        Task {
            try? await Task.sleep(for: .seconds(5))
            if removed?.id == meal.id { withAnimation(.snappy(duration: 0.2)) { removed = nil } }
        }
    }

    @ViewBuilder private var undoToast: some View {
        if let meal = removed {
            HStack(spacing: 12) {
                Text("Removed \(meal.displayName)").font(.az(15, .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                PillButton(title: "Undo", style: .card) {
                    change { try $0.restoreMeal(meal.id) }
                    withAnimation(.snappy(duration: 0.2)) { removed = nil }
                }
            }
            .foregroundStyle(AZColor.buttonInk)
            .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 10)
            .background(AZColor.button, in: .rect(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, AZSpacing.gutter)
            .padding(.bottom, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// A write to the shown day's log. Removing keeps the row (never delete what the person logged).
    private func change(_ write: (AZStore) throws -> Void) {
        guard (try? write(environment.store)) != nil else { return }
        withAnimation(.snappy(duration: 0.2)) { environment.changed() }
    }

    private func icon(_ source: Meal.Source) -> String {
        switch source {
        case .photo: "camera.fill"
        case .barcode: "barcode"
        case .typed: "text.cursor"
        case .favorite: "star.fill"
        }
    }
}

/// The supplements list: what the person takes, a search over common ones, and a way to add their own.
private struct SupplementsSheet: View {
    let onChange: () -> Void
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var current: [Supplement] = []
    @State private var form: SupplementForm.Draft?

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [SupplementSuggestion] { SupplementCatalog.search(query) }

    var body: some View {
        NavigationStack {
            List {
                if !current.isEmpty && typed.isEmpty {
                    Section("Yours") {
                        ForEach(current) { supplement in
                            Button {
                                form = .init(supplement: supplement, isNew: false)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(supplement.name).font(.az(16, .semibold)).foregroundStyle(AZColor.ink)
                                        Text(
                                            (supplement.everyDay ? "Every Day" : Self.days(supplement.weekdays))
                                                + (supplement.remindMinute.map { " \u{00B7} " + Self.time($0) } ?? "")
                                        )
                                        .font(.az(13)).foregroundStyle(AZColor.muted)
                                    }
                                    Spacer()
                                    Text(supplement.amountText).font(.az(14.5)).foregroundStyle(AZColor.muted)
                                }
                            }
                            .swipeActions {
                                Button("Remove", role: .destructive) {
                                    try? environment.store.removeSupplement(supplement.id)
                                    reload()
                                    onChange()
                                }
                            }
                        }
                    }
                }
                Section(typed.isEmpty ? "Common" : "Results") {
                    if !typed.isEmpty {
                        Button {
                            form = .init(supplement: Supplement(name: typed, amount: 1, unit: .mg), isNew: true)
                        } label: {
                            Label("Add \"\(typed)\"", systemImage: "plus").font(.az(16, .semibold))
                        }
                    }
                    ForEach(results) { item in
                        Button {
                            form = .init(
                                supplement: Supplement(
                                    name: item.name, amount: item.amount, unit: item.unit, micronutrient: item.micronutrient),
                                isNew: true)
                        } label: {
                            HStack {
                                Text(item.name).font(.az(16)).foregroundStyle(AZColor.ink)
                                Spacer()
                                Text(Supplement(name: item.name, amount: item.amount, unit: item.unit).amountText)
                                    .font(.az(14.5)).foregroundStyle(AZColor.muted)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Supplements")
            .navigationTitle("Supplements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear(perform: reload)
            .sheet(item: $form) { draft in
                SupplementForm(draft: draft) { saved in
                    if let saved { try environment.store.saveSupplement(saved) }
                    reload()
                    onChange()
                } onRemove: {
                    try environment.store.removeSupplement(draft.supplement.id)
                    reload()
                    onChange()
                }
            }
        }
        .presentationDetents([.large])
    }

    private func reload() { current = (try? environment.store.supplements()) ?? [] }

    /// "8:00 AM" for minutes after midnight.
    static func time(_ minute: Int) -> String {
        (Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now)
            .formatted(date: .omitted, time: .shortened)
    }

    private static func days(_ weekdays: [Int]) -> String {
        weekdays.map { String(PlannedSession.weekdayNames[$0 - 1].prefix(3)) }.joined(separator: " ")
    }
}

/// Edits one supplement: name, amount, unit, what it counts as, and which days.
private struct SupplementForm: View {
    struct Draft: Identifiable {
        var supplement: Supplement
        var isNew: Bool
        var id: UUID { supplement.id }
    }

    let draft: Draft
    let onSave: (Supplement?) throws -> Void
    let onRemove: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var amount: String
    @State private var unit: SupplementUnit
    @State private var counts: Micronutrient?
    @State private var weekdays: Set<Int>
    @State private var saveFailed = false
    @State private var remind: Bool
    @State private var remindTime: Date
    @State private var notificationsDenied = false

    private static let letters = ["M", "T", "W", "T", "F", "S", "S"]

    init(draft: Draft, onSave: @escaping (Supplement?) throws -> Void, onRemove: @escaping () throws -> Void) {
        self.draft = draft
        self.onSave = onSave
        self.onRemove = onRemove
        let s = draft.supplement
        _name = State(initialValue: s.name)
        _amount = State(initialValue: s.amount == s.amount.rounded() ? String(Int(s.amount)) : String(s.amount))
        _unit = State(initialValue: s.unit)
        _counts = State(initialValue: s.micronutrient)
        _weekdays = State(initialValue: Set(s.weekdays))
        _remind = State(initialValue: s.remindMinute != nil)
        let minute = s.remindMinute ?? 8 * 60
        _remindTime = State(
            initialValue: Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now)
    }

    /// Asks for notifications the first time a reminder is turned on, and notes when they are off.
    private func checkNotifications() async {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        notificationsDenied = await center.notificationSettings().authorizationStatus == .denied
    }

    private var parsedAmount: Double? {
        Double(amount.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil }
    }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && parsedAmount != nil && !weekdays.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).textInputAutocapitalization(.words)
                    HStack {
                        Text("Amount")
                        TextField("Amount", text: $amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    Picker("Unit", selection: $unit) {
                        ForEach(SupplementUnit.allCases, id: \.self) { Text($0.pickerName).tag($0) }
                    }
                    .pickerStyle(.menu)
                    Picker("Counts As", selection: $counts) {
                        Text("None").tag(Micronutrient?.none)
                        ForEach(Micronutrient.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    .pickerStyle(.menu)
                    if let counts, let note = SupplementMath.note(for: counts, unit: unit) {
                        Text(note).font(.az(13)).foregroundStyle(AZColor.muted)
                    }
                }
                Section("Days") {
                    HStack(spacing: 6) {
                        ForEach(1...7, id: \.self) { day in
                            let on = weekdays.contains(day)
                            Button {
                                if on { weekdays.remove(day) } else { weekdays.insert(day) }
                            } label: {
                                Text(Self.letters[day - 1])
                                    .font(.az(15, .bold))
                                    .foregroundStyle(on ? AZColor.buttonInk : AZColor.ink)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(on ? AZColor.button : AZColor.fill, in: .rect(cornerRadius: AZRadius.tile))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(PlannedSession.weekdayNames[day - 1])
                            .accessibilityValue(on ? "On" : "Off")
                        }
                    }
                    Button("Every Day") { weekdays = Set(1...7) }.disabled(weekdays.count == 7)
                }
                Section {
                    HStack {
                        Text("Remind Me").font(.az(16, .semibold))
                        Spacer()
                        SquareToggle(isOn: $remind, label: "Remind Me")
                    }
                    if remind {
                        DatePicker("Time", selection: $remindTime, displayedComponents: .hourAndMinute).font(.az(16, .semibold))
                        if notificationsDenied {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Notifications are off for AZfit, so this won't remind you.")
                                    .font(.az(13)).foregroundStyle(AZColor.muted)
                                Button("Open Settings") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                                }
                                .font(.az(13, .semibold))
                            }
                        }
                    }
                }
                .onChange(of: remind) { _, on in
                    if on { Task { await checkNotifications() } }
                }
                if !draft.isNew {
                    Section {
                        Button("Remove", role: .destructive) {
                            do {
                                try onRemove()
                                dismiss()
                            } catch { saveFailed = true }
                        }
                    }
                }
            }
            .navigationTitle(draft.isNew ? "New Supplement" : "Edit Supplement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let value = parsedAmount else { return }
                        var saved = draft.supplement
                        saved.name = name.trimmingCharacters(in: .whitespaces)
                        saved.amount = value
                        saved.unit = unit
                        saved.micronutrient = counts
                        saved.weekdays = Supplement.normalized(weekdays)
                        let time = Calendar.current.dateComponents([.hour, .minute], from: remindTime)
                        saved.remindMinute = remind ? SupplementReminders.minutes(hour: time.hour ?? 8, minute: time.minute ?? 0) : nil
                        do {
                            try onSave(saved)
                            dismiss()
                        } catch { saveFailed = true }
                    }
                    .disabled(!canSave)
                }
            }
            .alert("Could Not Save Supplement", isPresented: $saveFailed) { Button("OK") {} }
        }
        .presentationDetents([.large])
    }
}

private struct WaterDay: Identifiable {
    let day: String
    let ml: Double
    let goal: Double
    var id: String { day }
}

private struct WaterSummary: View {
    let ml: Double
    let goal: Double

    var amounts: String { "\((ml / 1000).formatted()) of \((goal / 1000).formatted())" }

    var body: some View {
        let glasses = ml / WaterLog.glassMl
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Water").font(.az(16, .bold))
                Text("\(amounts) L").font(.az(14.5, .semibold)).foregroundStyle(AZColor.muted).monospacedDigit()
            }
            MeterBar(value: ml / goal, color: AZColor.water, track: AZColor.track, height: 6)
            Text("\(glasses.formatted()) \(glasses == 1 ? "glass" : "glasses") of 250 ml")
                .font(.az(13)).foregroundStyle(AZColor.muted)
        }
    }
}

private struct WaterEditSheet: View {
    let water: WaterDay
    let onSave: (WaterEdit) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft = WaterEdit.adjust(0)
    @State private var typedTotal: String?
    @State private var custom = ""
    @State private var saveFailed = false

    private var edit: WaterEdit? {
        if let typedTotal { return WaterEdit.millilitres(typedTotal).map(WaterEdit.set) }
        return draft
    }

    private var totalText: Binding<String> {
        Binding(
            get: { typedTotal ?? draft.total(from: water.ml).formatted(.number.grouping(.never)) },
            set: { typedTotal = $0 })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SectionLabel(text: AppEnvironment.caption(water.day))
                    WaterSummary(ml: edit?.total(from: water.ml) ?? water.ml, goal: water.goal)
                    amountField("Day Total", text: totalText)
                    if edit == nil {
                        Text("Enter an amount up to 10 L, like 1.5 L or 1500 ml.").font(.az(14)).foregroundStyle(AZColor.muted)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: "Quick Adjustments")
                        quickAmounts(sign: 1)
                        quickAmounts(sign: -1)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        amountField("Custom Amount", text: $custom)
                        let amount = WaterEdit.millilitres(custom) ?? 0
                        HStack {
                            PillButton(title: "Add", style: .fill) {
                                adjust(by: amount)
                                custom = ""
                            }
                            PillButton(title: "Subtract", style: .fill) {
                                adjust(by: -amount)
                                custom = ""
                            }
                        }
                        .disabled(amount <= 0 || edit == nil)
                        .opacity(amount <= 0 || edit == nil ? 0.4 : 1)
                    }
                }
                .padding(AZSpacing.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AZColor.background)
            .navigationTitle("Edit Water")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let edit else { return }
                        do {
                            try onSave(edit)
                            dismiss()
                        } catch {
                            saveFailed = true
                        }
                    }
                    .disabled(edit == nil || !custom.isEmpty)
                }
            }
            .alert("Could Not Save Water", isPresented: $saveFailed) { Button("OK") {} }
        }
        .presentationDetents([.large])
    }

    private func amountField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(text: title)
            TextField("1.5 L or 1500 ml (20 or less is litres)", text: text)
                .accessibilityLabel("\(title) in millilitres or litres")
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.az(17, .semibold)).monospacedDigit()
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .background(AZColor.fill, in: .rect(cornerRadius: AZRadius.row))
        }
    }

    private func quickAmounts(sign: Int) -> some View {
        HStack(spacing: 6) {
            ForEach([100, 250, 500, 750], id: \.self) { ml in
                Button {
                    adjust(by: Double(sign * ml))
                } label: {
                    Text("\(sign > 0 ? "+" : "-")\(ml) ml")
                        .font(.az(14, .semibold)).monospacedDigit()
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(AZColor.fill, in: .rect(cornerRadius: AZRadius.row))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(sign > 0 ? "Add" : "Subtract") \(ml) millilitres")
            }
        }
        .disabled(edit == nil)
    }

    private func adjust(by amount: Double) {
        guard let edit else { return }
        draft = edit.adjusted(by: amount, from: water.ml)
        typedTotal = nil
    }
}

// MARK: Shared breakdown pieces

/// One macro: grams eaten over the day's target, with a bar for how much of it that is.
private struct MacroColumn: View {
    let name: String
    let value: Int
    let target: Int?
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.az(13, .semibold)).foregroundStyle(AZColor.divMuted)
            HStack(spacing: 0) {
                Text("\(value)").fontWeight(.heavy)
                Text(target.map { "/\($0)g" } ?? "g").fontWeight(.medium).foregroundStyle(AZColor.divMuted)
            }
            .font(.az(16))
            .monospacedDigit()
            MeterBar(value: target.map { Double(value) / Double(max($0, 1)) } ?? 0, color: color, track: AZColor.card, height: 5)
        }
        .frame(maxWidth: .infinity)
    }
}

/// One micronutrient against its goal.
private struct MicroRow: View {
    let micro: Micronutrient
    let amount: Double
    let goal: Double

    var body: some View {
        let fraction = amount / goal
        let over = micro.isLimit && fraction > 1
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(micro.title).font(.az(15, .semibold))
                if micro.isLimit { Text("Limit").font(.az(12.5, .semibold)).foregroundStyle(AZColor.faint) }
                Spacer()
                Text("\(Self.amount(amount)) / \(Self.amount(goal)) \(micro.unit)")
                    .font(.az(14, .semibold)).foregroundStyle(over ? AZColor.lagging : AZColor.muted).monospacedDigit()
            }
            MeterBar(value: fraction, color: over ? AZColor.lagging : micro.isLimit ? AZColor.limit : AZColor.accent, height: 5)
        }
        .accessibilityElement(children: .combine)
    }

    /// 2,300, 18, 0.4
    static func amount(_ value: Double) -> String {
        value >= 100
            ? Int(value.rounded()).grouped : value >= 10 ? "\(Int(value.rounded()))" : String(format: "%g", (value * 10).rounded() / 10)
    }
}

/// What the meal breakdown sheet needs: the meal's foods and the day's goals to measure them against.
private struct MealBreakdownPayload: Identifiable {
    let slot: Meal.Slot
    let meals: [Meal]
    let dayLabel: String
    let targetKcal: Int?
    let targets: (protein: Int, carbs: Int, fat: Int)?
    let microGoals: [Micronutrient: Double]
    var id: Meal.Slot { slot }

    init(slot: Meal.Slot, meals: [Meal], dayLabel: String, food: FoodSummary?) {
        self.slot = slot
        self.meals = meals
        self.dayLabel = dayLabel
        targetKcal = food?.targetKcal
        targets = food?.targets
        microGoals = food?.microGoals ?? [:]
    }
}

/// One meal's calories, macros (against the day's targets), micronutrients and foods.
private struct MealBreakdownSheet: View {
    let payload: MealBreakdownPayload
    @State private var allMicros = false

    var body: some View {
        let total = MealMath.breakdown(payload.meals)
        let shown = allMicros ? Micronutrient.allCases : Micronutrient.defaultList(including: total.micros)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(payload.slot.title), \(payload.dayLabel)").font(.az(22, .heavy)).tracking(-0.44)
                Text(total.kcal.grouped).font(.az(52, .heavy)).tracking(-2).monospacedDigit().padding(.top, 8)
                Text("kcal").font(.az(15)).foregroundStyle(AZColor.muted)
                if let share = total.share(ofKcal: payload.targetKcal) {
                    Text("\(Int((share * 100).rounded()))% of your daily calories").font(.az(15, .semibold)).padding(.top, 2)
                }
                HStack(spacing: 18) {
                    MacroColumn(name: "Protein", value: total.proteinG, target: payload.targets?.protein, color: AZColor.protein)
                    MacroColumn(name: "Carbs", value: total.carbsG, target: payload.targets?.carbs, color: AZColor.carbs)
                    MacroColumn(name: "Fat", value: total.fatG, target: payload.targets?.fat, color: AZColor.fat)
                }
                .padding(.top, 20)
                if total.foodsWithMicros > 0 { micronutrients(total, shown: shown).padding(.top, 28) }
                SectionHeader(title: "Foods", note: "\(total.foods)").padding(.top, 28)
                HairlineStack {
                    ForEach(payload.meals) { food($0) }
                }
                .padding(.top, 4)
            }
            .padding(AZSpacing.gutter)
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.medium, .large])
        .background(AZColor.background)
    }

    private func micronutrients(_ total: MealBreakdown, shown: [Micronutrient]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(
                title: "Micronutrients",
                note: total.foodsWithMicros < total.foods ? "From \(total.foodsWithMicros) of \(total.foods) foods" : nil)
            if total.foodsWithMicros < total.foods {
                Text("Only foods from search, a barcode or the database carry these. Quick add and photo meals don't.")
                    .font(.az(13.5)).foregroundStyle(AZColor.muted).padding(.top, 4)
            }
            VStack(spacing: 14) {
                ForEach(shown) { micro in
                    MicroRow(micro: micro, amount: total.micros[micro.rawValue] ?? 0, goal: payload.microGoals[micro] ?? micro.dailyValue)
                }
            }
            .padding(.top, 14)
            Button(allMicros ? "Show Fewer" : "Show All \(Micronutrient.allCases.count)") {
                withAnimation(.snappy(duration: 0.2)) { allMicros.toggle() }
            }
            .font(.az(14.5, .bold))
            .foregroundStyle(AZColor.accent)
            .padding(.top, 14)
        }
    }

    private func food(_ meal: Meal) -> some View {
        let detail = meal.detail { $0.formatted(date: .omitted, time: .shortened) }
        let macros = "P \(Int(meal.proteinG.rounded()))g  C \(Int(meal.carbsG.rounded()))g  F \(Int(meal.fatG.rounded()))g"
        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(meal.displayName).font(.az(16, .bold)).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.az(14)).foregroundStyle(AZColor.muted) }
                Text(macros).font(.az(13)).foregroundStyle(AZColor.faint).monospacedDigit()
            }
            Spacer(minLength: 0)
            Text(Int(meal.kcal.rounded()).grouped).font(.az(16, .bold)).monospacedDigit()
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Edits a logged food: how many servings (the calories and macros scale with it), the name, the meal and the time.
/// Calories or macros typed after that win over the scaling.
private struct MealEditSheet: View {
    let meal: Meal
    var onSave: (Meal) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var servings: String
    @State private var kcal: String
    @State private var protein: String
    @State private var carbs: String
    @State private var fat: String
    @State private var micros: [Micronutrient: String]
    @State private var microsOpen = false
    @State private var slot: Meal.Slot
    @State private var time: Date
    @State private var hasTime: Bool

    init(meal: Meal, onSave: @escaping (Meal) -> Void) {
        self.meal = meal
        self.onSave = onSave
        _name = State(initialValue: meal.displayName)
        _servings = State(initialValue: meal.gramPortion.map(Food.trim) ?? "1")
        _kcal = State(initialValue: Self.text(meal.kcal))
        _protein = State(initialValue: Self.text(meal.proteinG))
        _carbs = State(initialValue: Self.text(meal.carbsG))
        _fat = State(initialValue: Self.text(meal.fatG))
        _micros = State(initialValue: Self.microTexts(meal.micros, factor: 1))
        _slot = State(initialValue: meal.mealSlot)
        _time = State(initialValue: meal.at)
        _hasTime = State(initialValue: meal.hasTime)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Edit Food").font(.az(22, .heavy)).tracking(-0.44)
                field("Name", $name, numeric: false)
                field(meal.gramPortion == nil ? "Servings" : "Amount (g)", $servings)
                    .onChange(of: servings) { _, new in
                        guard let value = Double(new.trimmingCharacters(in: .whitespaces)), value > 0 else { return }
                        let factor = value / (meal.gramPortion ?? 1)
                        let scaled = MealMath.scaled(meal, servings: factor)
                        kcal = Self.text(scaled.kcal)
                        protein = Self.text(scaled.proteinG)
                        carbs = Self.text(scaled.carbsG)
                        fat = Self.text(scaled.fatG)
                        // Only rescale label micros; ones typed into a food that had none stay as typed.
                        if meal.micros?.isEmpty == false { micros = Self.microTexts(meal.micros, factor: factor) }
                    }
                HStack(spacing: 10) {
                    field("Calories", $kcal)
                    field("Protein (g)", $protein)
                }
                HStack(spacing: 10) {
                    field("Carbs (g)", $carbs)
                    field("Fat (g)", $fat)
                }
                MicronutrientFields(
                    values: $micros, isOpen: $microsOpen, title: meal.micros?.isEmpty == false ? "Micronutrients" : "Add Micronutrients")
                VStack(alignment: .leading, spacing: 7) {
                    SectionLabel(text: "Meal")
                    Picker("Meal", selection: $slot) {
                        ForEach(Meal.Slot.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                HStack {
                    Text("Log Time").font(.az(16, .semibold))
                    Spacer()
                    SquareToggle(isOn: $hasTime, label: "Log Time")
                }
                if hasTime {
                    DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).font(.az(16, .semibold))
                }
                PrimaryButton(title: "Save") { save() }
                    .disabled(edited == nil)
                    .opacity(edited == nil ? 0.4 : 1)
            }
            .padding(AZSpacing.gutter)
        }
        .scrollDismissesKeyboard(.interactively)
        .presentationDetents([.large])
        .background(AZColor.background)
    }

    private func field(_ label: String, _ text: Binding<String>, numeric: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(text: label)
            TextField("", text: text)
                .font(.az(17, .semibold))
                .monospacedDigit()
                .keyboardType(numeric ? .decimalPad : .default)
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                .background(AZColor.fill, in: .rect(cornerRadius: 16, style: .continuous))
        }
    }

    /// What the micronutrient fields say: nil when a field isn't a number, `.some(nil)` when all are empty.
    private var typedMicros: [String: Double]?? {
        var typed: [String: Double] = [:]
        for (micro, text) in micros {
            guard let value = DescribeMealView.number(text) else { return nil }
            if let value { typed[micro.rawValue] = value }
        }
        return .some(typed.isEmpty ? nil : typed)
    }

    private static func microTexts(_ micros: [String: Double]?, factor: Double) -> [Micronutrient: String] {
        var result: [Micronutrient: String] = [:]
        for micro in Micronutrient.allCases {
            if let value = micros?[micro.rawValue] { result[micro] = text(value * factor) }
        }
        return result
    }

    private var edited: Meal? {
        guard let microOverride = typedMicros else { return nil }
        if meal.gramPortion != nil {
            guard let grams = Self.number(servings), let k = Self.number(kcal), let p = Self.number(protein),
                let c = Self.number(carbs), let f = Self.number(fat)
            else { return nil }
            let at = hasTime ? onMealDay(time) : meal.at
            guard
                var result = MealMath.editedGramMeal(
                    meal, baseName: name, grams: grams, slot: slot, at: at, hasTime: hasTime, micros: microOverride)
            else { return nil }
            // Calories or macros typed after the grams win over the scaling.
            guard k >= 0, k <= MealMath.maxTypedKcal, p >= 0, c >= 0, f >= 0 else { return nil }
            result.kcal = k
            result.proteinG = p
            result.carbsG = c
            result.fatG = f
            return result
        }
        guard let factor = Self.number(servings), let k = Self.number(kcal), let p = Self.number(protein),
            let c = Self.number(carbs), let f = Self.number(fat)
        else { return nil }
        return MealMath.editedMeal(
            meal, name: Meal.name(base: name, portion: meal.portion), servings: factor, kcal: k, proteinG: p, carbsG: c, fatG: f,
            slot: slot,
            at: hasTime ? onMealDay(time) : meal.at, hasTime: hasTime, micros: microOverride)
    }

    /// The chosen time of day on the day the food was logged for.
    private func onMealDay(_ time: Date) -> Date {
        guard let day = Day.date(meal.day) else { return time }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Calendar.current.date(bySettingHour: parts.hour ?? 12, minute: parts.minute ?? 0, second: 0, of: day) ?? time
    }

    private func save() {
        guard let edited else { return }
        onSave(edited)
        dismiss()
    }

    private static func text(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private static func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? 0 : Double(trimmed)
    }
}

#Preview {
    NavigationStack { EatView() }.environment(Router()).environment(AppEnvironment.preview())
}

// MARK: - Sources and caffeine sheets

/// What the sources sheet needs: what does and doesn't count toward the day's micronutrients.
private struct CoveragePayload: Identifiable {
    let day: String
    let dayLabel: String
    let coverage: MicroCoverage
    var id: String { day }
}

/// Which foods and supplements add no micronutrients and why, and what does count.
private struct CoverageSheet: View {
    let payload: CoveragePayload
    var onEdit: (Meal) -> Void

    var body: some View {
        let coverage = payload.coverage
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Micronutrient Sources").font(.az(22, .heavy)).tracking(-0.44)
                Text(payload.dayLabel).font(.az(15)).foregroundStyle(AZColor.muted)
                if !coverage.hasGaps {
                    Text("Everything you logged counts.").font(.az(15, .semibold)).padding(.top, 16)
                }
                if !coverage.foodGaps.isEmpty {
                    SectionHeader(title: "Foods Not Counting", note: "\(coverage.foodGaps.count)").padding(.top, 24)
                    HairlineStack {
                        ForEach(coverage.foodGaps) { gap in foodRow(gap) }
                    }
                    .padding(.top, 4)
                }
                if !coverage.supplementGaps.isEmpty {
                    SectionHeader(title: "Supplements Not Counting", note: "\(coverage.supplementGaps.count)").padding(.top, 24)
                    HairlineStack {
                        ForEach(coverage.supplementGaps) { gap in supplementRow(gap) }
                    }
                    .padding(.top, 4)
                }
                SectionHeader(title: "What Counts").padding(.top, 24)
                Text(MicroCoverage.countsSummary).font(.az(14.5)).foregroundStyle(AZColor.muted).padding(.top, 6)
            }
            .padding(AZSpacing.gutter)
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.medium, .large])
        .background(AZColor.background)
    }

    private func foodRow(_ gap: FoodGap) -> some View {
        let detail = gap.meal.detail { $0.formatted(date: .omitted, time: .shortened) }
        return Button {
            onEdit(gap.meal)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(gap.meal.displayName).font(.az(16, .bold)).lineLimit(1)
                    if !detail.isEmpty { Text(detail).font(.az(14)).foregroundStyle(AZColor.muted).lineLimit(1) }
                }
                Spacer(minLength: 8)
                Text(gap.reason).font(.az(13.5, .semibold)).foregroundStyle(AZColor.muted)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(AZColor.faint).padding(.top, 4)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(gap.meal.displayName), \(gap.reason)")
        .accessibilityHint("Opens the food to add micronutrients")
    }

    private func supplementRow(_ gap: SupplementGap) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(gap.supplement.name).font(.az(16, .bold)).lineLimit(1)
                Text(gap.supplement.amountText).font(.az(14)).foregroundStyle(AZColor.muted)
            }
            Spacer(minLength: 8)
            Text(gap.reason).font(.az(13.5, .semibold)).foregroundStyle(AZColor.muted).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

/// What the caffeine sheet needs.
private struct CaffeinePayload: Identifiable {
    let day: String
    let dayLabel: String
    let isToday: Bool
    let totalMg: Double
    let goalMg: Double
    let meals: [Meal]
    let supplements: [TakenSupplement]
    /// Yesterday's intakes, which still decay into this day.
    let carryIn: [CaffeineIntake]
    var id: String { day }
}

/// The caffeine in the body across a day, with the sleep line, now, and what was taken.
private struct CaffeineSheet: View {
    let payload: CaffeinePayload

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Caffeine").font(.az(22, .heavy)).tracking(-0.44)
                Text(payload.dayLabel).font(.az(15)).foregroundStyle(AZColor.muted)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(MicroRow.amount(payload.totalMg)).font(.az(40, .heavy)).tracking(-1.5).monospacedDigit()
                    Text("/ \(MicroRow.amount(payload.goalMg)) mg").font(.az(16, .semibold)).foregroundStyle(AZColor.muted)
                }
                .padding(.top, 10)
                .accessibilityElement(children: .combine)
                if payload.isToday {
                    TimelineView(.everyMinute) { context in content(now: context.date) }
                } else {
                    content(now: nil)
                }
            }
            .padding(AZSpacing.gutter)
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.medium, .large])
        .background(AZColor.background)
    }

    private func content(now: Date?) -> some View {
        let status = CaffeineMath.status(meals: payload.meals, supplements: payload.supplements, now: now ?? .now)
        let dayStart = Day.date(payload.day) ?? .now
        let series = CaffeineMath.series(status.intakes, carryIn: payload.carryIn, dayStart: dayStart)
        return VStack(alignment: .leading, spacing: 0) {
            if now != nil, let line = status.line(time: { $0.formatted(date: .omitted, time: .shortened) }) {
                Text(line).font(.az(15, .semibold)).padding(.top, 2)
            }
            if series.isEmpty {
                Text("No timed caffeine to chart.").font(.az(14.5)).foregroundStyle(AZColor.muted).padding(.top, 16)
            } else {
                chart(series, status: status, now: now).padding(.top, 20)
            }
            SectionHeader(title: "Intakes", note: "\(status.intakes.count + status.untimed.count)").padding(.top, 24)
            HairlineStack {
                ForEach(Array(status.intakes.enumerated()), id: \.offset) { _, intake in
                    row(intake, time: intake.at.formatted(date: .omitted, time: .shortened))
                }
            }
            .padding(.top, 4)
            if !status.untimed.isEmpty {
                Text("No time, not in the chart").font(.az(14, .semibold)).foregroundStyle(AZColor.muted).padding(.top, 14)
                HairlineStack {
                    ForEach(Array(status.untimed.enumerated()), id: \.offset) { _, intake in row(intake, time: nil) }
                }
                .padding(.top, 2)
            }
        }
    }

    private func chart(_ series: [(at: Date, mg: Double)], status: CaffeineStatus, now: Date?) -> some View {
        let peak = series.max { $0.mg < $1.mg }
        let top = max(peak?.mg ?? 0, CaffeineMath.sleepFriendlyMg * 1.5) * 1.2
        let tick = top * 0.07
        let sleep = CaffeineMath.sleepFriendlyMg
        return Chart {
            ForEach(Array(series.enumerated()), id: \.offset) { _, point in
                AreaMark(x: .value("Time", point.at), y: .value("mg", point.mg)).foregroundStyle(AZColor.caffeine.opacity(0.18))
                LineMark(x: .value("Time", point.at), y: .value("mg", point.mg)).foregroundStyle(AZColor.caffeine)
            }
            RuleMark(y: .value("Sleep-friendly", sleep))
                .foregroundStyle(AZColor.muted)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .annotation(position: .top, alignment: .leading, spacing: 2) {
                    Text("Sleep-friendly").font(.az(11.5, .semibold)).foregroundStyle(AZColor.muted)
                }
            ForEach(Array(status.intakes.enumerated()), id: \.offset) { _, intake in
                RuleMark(x: .value("Intake", intake.at), yStart: .value("mg", 0), yEnd: .value("mg", tick))
                    .foregroundStyle(AZColor.ink)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            if let now, let first = series.first?.at, let last = series.last?.at, (first...last).contains(now) {
                RuleMark(x: .value("Now", now))
                    .foregroundStyle(AZColor.accent)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .annotation(position: .top, alignment: .center, spacing: 2) {
                        Text("\(Int(status.inBodyMg.rounded())) mg now").font(.az(11.5, .bold)).foregroundStyle(AZColor.accent)
                    }
            }
        }
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                AxisGridLine().foregroundStyle(AZColor.hairline)
                AxisValueLabel(format: .dateTime.hour(), anchor: .top).foregroundStyle(AZColor.muted)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(AZColor.hairline)
                AxisValueLabel().foregroundStyle(AZColor.muted)
            }
        }
        .frame(height: 200)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary(peak: peak, status: status, now: now))
    }

    private func summary(peak: (at: Date, mg: Double)?, status: CaffeineStatus, now: Date?) -> String {
        var text = "Caffeine in your body."
        if let peak {
            text += " Peak \(Int(peak.mg.rounded())) mg at \(peak.at.formatted(date: .omitted, time: .shortened))."
        }
        if now != nil { text += " About \(Int(status.inBodyMg.rounded())) mg now." }
        return text
    }

    private func row(_ intake: CaffeineIntake, time: String?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(intake.name).font(.az(16, .bold)).lineLimit(1)
                if let time { Text(time).font(.az(14)).foregroundStyle(AZColor.muted) }
            }
            Spacer(minLength: 8)
            Text("\(MicroRow.amount(intake.mg)) mg").font(.az(15, .semibold)).monospacedDigit()
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
