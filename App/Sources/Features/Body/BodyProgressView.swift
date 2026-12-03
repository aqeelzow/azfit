import AZMath
import AZModel
import AZStore
import SwiftUI

/// Progress: the trend weight over a range (with the day Div last changed the target), the week-by-week change
/// against the goal, and estimated one-rep maxes for the lifts done most. Named BodyProgressView so it does not clash
/// with SwiftUI's ProgressView. Design: design/source/src/Progress.html
struct BodyProgressView: View {
    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @State private var range = Range.threeMonths
    /// The trend point under the finger while scrubbing the chart.
    @State private var scrubbed: Int?
    /// "trend" or "scale": which weight the header shows, kept per viewer.
    @AppStorage("progress.weightMode") private var weightMode = "trend"
    /// Daily calories and protein drawn over the weight chart, kept per viewer.
    @AppStorage("progress.showCalories") private var showCalories = false
    @AppStorage("progress.showProtein") private var showProtein = false

    /// One overlaid series: points are 0...1 across the range and down the chart (0 is the top), with the day numbers
    /// they came from so the scrub can read them back.
    struct Overlay {
        var name: String
        var unit: String
        var color: Color
        var points: [CGPoint]
        /// Indexes in `points` where the line starts afresh: a day with nothing logged is a gap, not a zero.
        var breaks: Set<Int>
        var targetY: Double?
        var low: Double
        var high: Double
    }

    enum Range: String, CaseIterable, Identifiable {
        case month = "1M"
        case threeMonths = "3M"
        case sixMonths = "6M"
        case year = "1Y"
        case all = "All"
        var id: Self { self }
        /// Nil for every weigh-in.
        var days: Int? {
            switch self {
            case .month: 30
            case .threeMonths: 90
            case .sixMonths: 180
            case .year: 365
            case .all: nil
            }
        }
    }

    var body: some View {
        let store = environment.store
        let today = environment.today
        let weight = (try? store.weight(today: today, days: range.days)) ?? WeightSummary()
        let weeks = (try? store.weeklyChanges(today: today, weeks: 7)) ?? []
        let lifts = (try? store.liftTrends(today: today, days: range.days)) ?? []
        let history = try? store.targetHistory(today: today)
        VStack(spacing: 0) {
            TopBar(title: "Progress") {
                BackButton()
            } trailing: {
                IconButton(systemImage: "ruler", label: "Measurements") { router.push(.measurements) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        ForEach(Range.allCases) { option in
                            Chip(title: option.rawValue, isOn: range == option) { range = option }
                        }
                    }
                    .padding(.top, 16)
                    HStack(spacing: 8) {
                        Chip(title: "Calories", isOn: showCalories) { showCalories.toggle() }
                        Chip(title: "Protein", isOn: showProtein) { showProtein.toggle() }
                    }
                    .padding(.top, 8)

                    if weight.trend.isEmpty {
                        Text("No weigh-ins yet. Weigh in a few mornings a week and the trend shows up here.")
                            .font(.az(15)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 20)
                    } else {
                        trend(weight, divTarget: history).padding(.top, 20)
                    }

                    if weeks.contains(where: { $0.kg != nil }) {
                        SectionHeader(
                            title: WeeklyChangeChart.title(environment.profile),
                            note: WeeklyChangeChart.note(environment.profile, weightKg: weight.trend.last, units: environment.units)
                        )
                        .padding(.top, 28)
                        WeeklyChangeChart(
                            weeks: weeks, profile: environment.profile, weightKg: weight.trend.last, units: environment.units
                        )
                        .padding(.top, 6)
                    }

                    SectionHeader(title: "Strength", note: "Estimated 1 Rep Max").padding(.top, 28)
                    if lifts.isEmpty {
                        Text("Log a workout with weights and your lifts show up here.")
                            .font(.az(15)).foregroundStyle(AZColor.muted).padding(.top, 8)
                    } else {
                        HairlineStack {
                            ForEach(lifts, id: \.exerciseID) { lift($0) }
                        }
                        .padding(.top, 4)
                    }

                    ScansSection().padding(.top, 28)
                }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: "Weigh In") { router.push(.weighIn) }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.bottom, 8)
                .background(AZColor.background)
        }
        .azScreen()
    }

    // MARK: Trend

    private func trend(_ weight: WeightSummary, divTarget history: TargetHistory?) -> some View {
        let units = environment.units
        let first = weight.trendDays.first.flatMap { Day.date($0) }
        let last = weight.trendDays.last.flatMap { Day.date($0) }
        let span = max(first.flatMap { f in last.map { $0.timeIntervalSince(f) } } ?? 0, 1)
        // Where each point sits along the range, by date, so gaps between weigh-ins show as gaps.
        let xs = weight.trendDays.map { day in Day.date(day).flatMap { d in first.map { d.timeIntervalSince($0) / span } } ?? 0 }
        let divChange: (x: Double, from: Int, to: Int)? = history.flatMap { history in
            guard history.current.source == .div, let previous = history.previous, let first,
                let start = Day.date(history.current.startDay),
                start >= first
            else { return nil }
            return (min(start.timeIntervalSince(first) / span, 1), previous.kcal, history.current.kcal)
        }
        let selected: (day: String, trend: Double, reading: Double)? = scrubbed.flatMap { i in
            weight.trend.indices.contains(i) && weight.trendDays.indices.contains(i) && weight.readingsKg.indices.contains(i)
                ? (weight.trendDays[i], weight.trend[i], weight.readingsKg[i]) : nil
        }
        let scale = weightMode == "scale"
        let name = scale ? "Scale Weight" : "Trend Weight"
        let main: Double =
            scale
            ? (selected?.reading ?? weight.latestReadingKg ?? 0) : (selected?.trend ?? weight.trend.last ?? 0)
        let side: String? =
            if let selected {
                scale ? "Trend \(units.bodyWeight(selected.trend))" : "Scale \(units.bodyWeight(selected.reading))"
            } else if scale {
                if let change = weight.scaleChangeKg, weight.days > 0 {
                    "\(WeighInView.signed(change, units)) In \(Self.duration(weight.days))"
                } else {
                    weight.trendDays.last.map { "Weighed \(Self.weighed($0, today: environment.today))" }
                }
            } else if let change = weight.changeKg, weight.days > 0 {
                "\(WeighInView.signed(change, units)) In \(Self.duration(weight.days))"
            } else { nil }
        // Both lines share one scale in scale mode so the readings and the trend line up.
        let chartScale: [Double]? = scale ? weight.trend + weight.readingsKg : nil
        let overlays = overlays(weight, first: first, span: span)
        let grid = gridLines(fit: chartScale ?? weight.trend, units: units)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                Button {
                    weightMode = scale ? "trend" : "scale"
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 5) {
                            SectionLabel(text: selected.map { Self.full($0.day) } ?? name)
                            Image(systemName: "arrow.left.arrow.right").font(.system(size: 10, weight: .bold))
                                .foregroundStyle(AZColor.faint)
                        }
                        Text(units.bodyWeight(main)).font(.az(34, .heavy)).tracking(-1)
                            .contentTransition(.numericText())
                            .animation(.default, value: weightMode)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.selection, trigger: weightMode)
                .accessibilityLabel("Weight, showing \(name)")
                .accessibilityHint("Double tap to show \(scale ? "Trend Weight" : "Scale Weight")")
                Spacer()
                if let side {
                    Text(side).font(.az(14, .semibold)).foregroundStyle(AZColor.muted).padding(.bottom, 6)
                }
            }
            .monospacedDigit()

            if !overlays.isEmpty {
                caption(overlays, day: selected?.day)
            }

            ZStack(alignment: .topTrailing) {
                GeometryReader { geo in
                    let width = geo.size.width
                    ZStack(alignment: .topLeading) {
                        GridLines(fractions: grid.map(\.fraction)).stroke(AZColor.hairline, lineWidth: 1)
                        ForEach(grid.indices, id: \.self) { i in
                            Text(grid[i].label).font(.az(10.5, .semibold)).foregroundStyle(AZColor.faint).monospacedDigit()
                                .offset(y: grid[i].fraction * geo.size.height - 14)
                        }
                        ForEach(overlays.indices, id: \.self) { i in
                            let overlay = overlays[i]
                            if let targetY = overlay.targetY {
                                Path { p in
                                    let y = 4 + targetY * (geo.size.height - 8)
                                    p.move(to: CGPoint(x: 0, y: y))
                                    p.addLine(to: CGPoint(x: width, y: y))
                                }
                                .stroke(overlay.color.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                            }
                            OverlayLine(points: overlay.points, breaks: overlay.breaks)
                                .stroke(overlay.color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        }
                        if let divChange {
                            Path { p in
                                p.move(to: CGPoint(x: divChange.x * width, y: 4))
                                p.addLine(to: CGPoint(x: divChange.x * width, y: geo.size.height - 2))
                            }
                            .stroke(AZColor.divInk, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                        }
                        TrendLine(xs: xs, values: weight.trend, segments: weight.trendSegments, scale: chartScale)
                            .stroke(
                                AZColor.accent.opacity(scale ? 0.3 : 1),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        if scale {
                            TrendLine(xs: xs, values: weight.readingsKg, segments: weight.trendSegments, scale: chartScale)
                                .stroke(AZColor.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        }
                        if let i = scrubbed, xs.indices.contains(i), weight.trend.indices.contains(i), weight.readingsKg.indices.contains(i)
                        {
                            let x = xs[i] * width
                            Path { p in
                                p.move(to: CGPoint(x: x, y: 0))
                                p.addLine(to: CGPoint(x: x, y: geo.size.height))
                            }
                            .stroke(AZColor.ink.opacity(0.35), lineWidth: 1)
                            Circle().fill(AZColor.accent).frame(width: 12, height: 12)
                                .overlay(Circle().stroke(AZColor.background, lineWidth: 2))
                                .position(
                                    x: x,
                                    y: TrendLine.y(
                                        of: scale ? weight.readingsKg[i] : weight.trend[i], in: chartScale ?? weight.trend,
                                        rect: CGRect(origin: .zero, size: geo.size)))
                        }
                    }
                    .contentShape(.rect)
                    // Press briefly, then drag along the chart. A quick vertical swipe is still the page scrolling.
                    .gesture(
                        LongPressGesture(minimumDuration: 0.15).sequenced(before: DragGesture(minimumDistance: 0))
                            .onChanged { value in
                                guard case .second(true, let drag?) = value, width > 0 else { return }
                                let fraction = min(max(drag.location.x / width, 0), 1)
                                let nearest = xs.indices.min { abs(xs[$0] - fraction) < abs(xs[$1] - fraction) }
                                if nearest != scrubbed { scrubbed = nearest }
                            }
                            .onEnded { _ in scrubbed = nil }
                    )
                    .sensoryFeedback(.selection, trigger: scrubbed)
                }
                .frame(height: 130)
                .padding(.top, 20)

                if let divChange {
                    HStack(spacing: 0) {
                        Text("Target \(divChange.from.grouped) → \(divChange.to.grouped)")
                            .font(.az(12.5, .bold)).foregroundStyle(AZColor.divInk).monospacedDigit()
                        DivMark(size: 16).padding(.leading, 5)
                    }
                    .padding(.leading, 10).padding(.trailing, 4)
                    .frame(height: 26)
                    .background(AZColor.divTint, in: .rect(cornerRadius: 9, style: .continuous))
                }
            }
            .frame(height: 150)
            .padding(.top, 10)
            .accessibilityElement()
            .accessibilityLabel(accessibility(weight, units: units))

            if weight.trend.count == 1 {
                Text("One weigh-in so far. The line fills in as you weigh in.")
                    .font(.az(13.5)).foregroundStyle(AZColor.muted).padding(.top, 6)
            } else {
                axis(weight, first: first, last: last)
            }
        }
    }

    private func axis(_ weight: WeightSummary, first: Date?, last: Date?) -> some View {
        let count = range == .month ? 5 : 4
        let span = first.flatMap { f in last.map { $0.timeIntervalSince(f) } } ?? 0
        let long = range == .year || range == .all
        let labels: [String] = (0..<count).map { i in
            guard let first else { return "" }
            if i == count - 1 && weight.trendDays.last == environment.today { return "Today" }
            let date = first.addingTimeInterval(span * Double(i) / Double(count - 1))
            return long ? date.formatted(.dateTime.month(.abbreviated).year(.twoDigits)) : Self.axis(date)
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                ForEach(labels.indices, id: \.self) { i in
                    Text(labels[i]).foregroundStyle(i == count - 1 ? AZColor.ink : AZColor.faint)
                    if i < count - 1 { Spacer(minLength: 0) }
                }
            }
            .font(.az(12, .semibold))
            .foregroundStyle(AZColor.faint)
            .monospacedDigit()
            .padding(.top, 4)
        }
    }

    /// Round weight labels on hairlines across the chart, as fractions down it (0 is the top).
    private func gridLines(fit: [Double], units: UnitSystem) -> [(fraction: Double, label: String)] {
        guard fit.count > 1 else { return [(0.3, ""), (0.6, ""), (0.9, "")] }
        let bounds = TrendLine.bounds(of: fit)
        let factor = units.bodyWeight == .kg ? 1 : UnitSystem.poundsPerKg
        let ticks = ChartAxis.ticks(low: bounds.bottom * factor, high: bounds.top * factor, count: 3)
        let unit = units.bodyWeight == .kg ? "kg" : "lb"
        return ticks.reversed().enumerated().map { index, tick in
            let text = tick.formatted(.number.precision(.fractionLength(0...1)))
            return ((bounds.top - tick / factor) / (bounds.top - bounds.bottom), index == 0 ? "\(text) \(unit)" : text)
        }
    }

    /// The daily calories and protein the person switched on, over the weight chart's dates.
    private func overlays(_ weight: WeightSummary, first: Date?, span: Double) -> [Overlay] {
        guard showCalories || showProtein, let firstDay = weight.trendDays.first, let lastDay = weight.trendDays.last, let first
        else { return [] }
        let store = environment.store
        let intake = (try? store.dailyIntake(since: firstDay)) ?? [:]
        let target = try? store.target(on: environment.today)
        let plan = target.flatMap { Targets.macroPlan(for: $0, weightKg: weight.latestKg) }
        var out: [Overlay] = []
        if showCalories {
            out += series(
                name: "Calories", unit: "kcal", color: AZColor.water, intake: intake, days: (firstDay, lastDay), first: first,
                span: span, target: target.map { Double($0.kcal) }
            ) { $0.kcal }
        }
        if showProtein {
            out += series(
                name: "Protein", unit: "g", color: AZColor.fat, intake: intake, days: (firstDay, lastDay), first: first, span: span,
                target: plan.map { Double($0.proteinG) }
            ) { $0.proteinG }
        }
        return out
    }

    private func series(
        name: String, unit: String, color: Color, intake: [String: DailyIntake], days: (first: String, last: String), first: Date,
        span: Double, target: Double?, value: (DailyIntake) -> Double
    ) -> [Overlay] {
        var logged: [(day: String, x: Double, value: Double)] = []
        var day = days.first
        var guardCount = 0
        while day <= days.last, guardCount < 4000 {
            if let eaten = intake[day], value(eaten) > 0, let date = Day.date(day) {
                logged.append((day, date.timeIntervalSince(first) / span, value(eaten)))
            }
            day = Day.adding(1, to: day)
            guardCount += 1
        }
        guard let lo = logged.map(\.value).min(), let hi = logged.map(\.value).max() else { return [] }
        let bottom = min(lo, target ?? lo)
        let top = max(hi, target ?? hi)
        let pad = max((top - bottom) * 0.1, 1)
        func y(_ v: Double) -> Double { 1 - (v - (bottom - pad)) / ((top + pad) - (bottom - pad)) }
        var breaks: Set<Int> = [0]
        for i in logged.indices.dropFirst() where Day.adding(1, to: logged[i - 1].day) != logged[i].day { breaks.insert(i) }
        return [
            Overlay(
                name: name, unit: unit, color: color, points: logged.map { CGPoint(x: min(max($0.x, 0), 1), y: y($0.value)) },
                breaks: breaks, targetY: target.map(y), low: lo, high: hi)
        ]
    }

    /// Under the header: what each overlay covers, or the scrubbed day's values.
    private func caption(_ overlays: [Overlay], day: String?) -> some View {
        let store = environment.store
        let eaten = day.flatMap { (try? store.dailyIntake(since: $0))?[$0] }
        return HStack(spacing: 12) {
            ForEach(overlays.indices, id: \.self) { i in
                let overlay = overlays[i]
                let read: (DailyIntake) -> Double = { overlay.name == "Calories" ? $0.kcal : $0.proteinG }
                let text: String =
                    if day != nil {
                        eaten.map { "\(Int(read($0).rounded()).grouped) \(overlay.unit)" } ?? "Nothing Logged"
                    } else {
                        "\(overlay.name) \(Int(overlay.low.rounded()).grouped) - \(Int(overlay.high.rounded()).grouped) \(overlay.unit)"
                    }
                HStack(spacing: 5) {
                    Rectangle().fill(overlay.color).frame(width: 8, height: 3)
                    Text(text).font(.az(12.5, .semibold)).foregroundStyle(AZColor.muted)
                }
            }
        }
        .monospacedDigit()
        .frame(height: 18, alignment: .leading)
        .padding(.top, 4)
    }

    /// "Today", "Tue", or "Nov 3".
    static func weighed(_ day: String, today: String) -> String {
        day == today ? "Today" : when(day, today: today).capitalized
    }

    /// "Nov 18, 2026".
    static func full(_ day: String) -> String {
        Day.date(day)?.formatted(.dateTime.month(.abbreviated).day().year()) ?? day
    }

    private func accessibility(_ weight: WeightSummary, units: UnitSystem) -> String {
        guard let now = weight.trend.last, let start = weight.trend.first else { return "No trend yet" }
        return "Trend Weight from \(units.bodyWeight(start)) to \(units.bodyWeight(now)) over \(Self.duration(weight.days).lowercased())"
    }

    // MARK: Strength

    private func lift(_ lift: LiftTrend) -> some View {
        let units = environment.units
        let detail = "\(units.load(lift.best.loadKg)) × \(lift.best.reps) · \(Self.when(lift.bestDay, today: environment.today))"
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(lift.name).font(.az(16, .bold)).lineLimit(1)
                Text(detail).font(.az(13.5)).foregroundStyle(AZColor.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            if lift.points.count > 1 {
                Sparkline(values: lift.points)
                    .stroke(AZColor.accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 64, height: 24)
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text(units.load(lift.e1rmKg)).font(.az(16, .heavy)).lineLimit(1).fixedSize()
                if let change = lift.changeKg {
                    Text(Self.signedLoad(change, units)).font(.az(12.5, .bold)).foregroundStyle(AZColor.muted).fixedSize()
                }
            }
            .frame(minWidth: 64, alignment: .trailing)
        }
        .monospacedDigit()
        .frame(height: 56)
        .contentShape(.rect)
        .onTapGesture { router.push(.exercise(lift.exerciseID)) }
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Words

    /// "3 weeks", "5 days", "4 months".
    static func duration(_ days: Int) -> String {
        if days < 14 { return days == 1 ? "1 Day" : "\(days) Days" }
        if days < 60 { return "\(Int((Double(days) / 7).rounded())) Weeks" }
        return "\(Int((Double(days) / 30.4).rounded())) Months"
    }

    /// "today", "Tue", or "Nov 3" for older than a week.
    static func when(_ day: String, today: String) -> String {
        guard day != today, let date = Day.date(day) else { return "today" }
        return day >= Day.adding(-6, to: today)
            ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func axis(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }

    /// "+11 lb", "-2.5 kg", in the person's load unit.
    static func signedLoad(_ kg: Double, _ units: UnitSystem) -> String {
        let value = units.loadValue(kg)
        let unit = units.liftLoad == .lb ? "lb" : "kg"
        let text = abs(value) >= 10 ? String(format: "%.0f", abs(value)) : String(format: "%.1f", abs(value))
        return Double(text) == 0 ? "0 \(unit)" : "\(value < 0 ? "-" : "+")\(text) \(unit)"
    }

    /// A daily series over the chart: points are 0...1 across and down, and the line breaks at `breaks`.
    private nonisolated struct OverlayLine: Shape {
        var points: [CGPoint]
        var breaks: Set<Int>

        func path(in rect: CGRect) -> Path {
            Path { p in
                for (i, point) in points.enumerated() {
                    let at = CGPoint(x: rect.minX + rect.width * point.x, y: rect.minY + 4 + (rect.height - 8) * point.y)
                    if breaks.contains(i) {
                        p.move(to: at)
                        // A day on its own still shows as a short mark.
                        if !breaks.contains(i + 1) && i + 1 < points.count { continue }
                        p.addLine(to: CGPoint(x: at.x + 0.5, y: at.y))
                    } else {
                        p.addLine(to: at)
                    }
                }
            }
        }
    }

    /// Hairlines across the chart at these fractions down it.
    private nonisolated struct GridLines: Shape {
        var fractions: [Double]

        func path(in rect: CGRect) -> Path {
            Path { p in
                for fraction in fractions {
                    p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * fraction))
                    p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * fraction))
                }
            }
        }
    }

    /// The trend through points placed at `xs` (0 to 1 along the range), highest at the top with some headroom.
    private nonisolated struct TrendLine: Shape {
        var xs: [Double]
        var values: [Double]
        /// The restart each point belongs to; the line breaks where it changes.
        var segments: [Int] = []
        /// Values the vertical scale is fitted to when another line shares the chart; `values` when nil.
        var scale: [Double]?

        /// The weights at the bottom and top of the chart: the range with some headroom.
        static func bounds(of values: [Double]) -> (bottom: Double, top: Double) {
            guard let low = values.min(), let high = values.max() else { return (0, 1) }
            let pad = max((high - low) * 0.15, 0.3)
            return (low - pad, high + pad)
        }

        /// Where `value` sits down the chart: highest at the top with some headroom.
        static func y(of value: Double, in values: [Double], rect: CGRect) -> Double {
            if values.count <= 1 { return rect.midY }
            let b = bounds(of: values)
            return rect.minY + rect.height * (b.top - value) / (b.top - b.bottom)
        }

        func path(in rect: CGRect) -> Path {
            Path { p in
                let fit = scale ?? values
                guard let low = fit.min(), let high = fit.max(), values.count == xs.count else { return }
                if values.count == 1 {
                    p.move(to: CGPoint(x: rect.minX, y: rect.midY))
                    p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                    return
                }
                let pad = max((high - low) * 0.15, 0.3)
                let top = high + pad
                let span = top - (low - pad)
                for (i, value) in values.enumerated() {
                    let x = rect.minX + rect.width * xs[i]
                    let y = rect.minY + rect.height * (top - value) / span
                    let breaks = i == 0 || (segments.count == values.count && segments[i] != segments[i - 1])
                    breaks ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
                }
            }
        }
    }
}

#Preview {
    NavigationStack { BodyProgressView() }.environment(Router()).environment(AppEnvironment.preview())
}
