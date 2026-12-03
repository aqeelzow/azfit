import AZModel

/// Where calories and protein start, and the floor Div can never go below (D-017).
/// After the first weeks the Sunday review recalibrates calories from the scale (D-010), so the start only has to be
/// close.
public enum Targets {
    /// Resting energy, Mifflin-St Jeor: 10 × kg + 6.25 × cm - 5 × age, +5 for men, -161 for women, and the
    /// midpoint (-78) when sex isn't given.
    public static func bmr(sex: Sex?, weightKg: Double, heightCm: Double, age: Int) -> Double {
        let constant: Double =
            switch sex {
            case .male: 5
            case .female: -161
            case nil: -78
            }
        return 10 * weightKg + 6.25 * heightCm - 5 * Double(age) + constant
    }

    /// The person's floor: their BMR rounded up to 50, and never under 1,200. Proposed formula, D-017.
    /// Without sex, height or age it falls back to 1,200 for women and unknown, 1,500 for men.
    public static func calorieFloor(sex: Sex?, weightKg: Double?, heightCm: Double?, age: Int?) -> Int {
        let minimum = sex == .male ? 1_500 : 1_200
        guard let sex, let weightKg, let heightCm, let age else { return minimum }
        let bmr = bmr(sex: sex, weightKg: weightKg, heightCm: heightCm, age: age)
        return max(1_200, Int((bmr / 50).rounded(.up)) * 50)
    }

    /// Every number behind the first target, so onboarding can show the working.
    public struct StartingBreakdown: Sendable, Equatable {
        /// Resting energy (Mifflin-St Jeor).
        public var bmr: Int
        /// Lightly active plus training.
        public static let activity = 1.5
        public var maintenance: Int
        /// Per day for the goal's pace: negative to lose, positive to gain.
        public var goalAdjustment: Int
        /// The goal's pace, % of body weight per week.
        public var ratePctPerWeek: Double
        public var floor: Int
        /// The target: maintenance plus the adjustment, rounded to 50 and kept above the floor.
        public var kcal: Int
        /// The floor raised the target.
        public var heldAtFloor: Bool

        /// Maintenance to the nearest 50, for showing the working. With no adjustment it is the target itself, so a
        /// second rounding can't put them 50 apart.
        public var shownMaintenance: Int {
            goalAdjustment == 0 && !heldAtFloor ? kcal : Int((Double(maintenance) / 50).rounded()) * 50
        }

        /// What to show for the goal, so `shownMaintenance` plus this is the target. Held at the floor, it is the real
        /// adjustment, since the floor decided the target instead.
        public var shownAdjustment: Int { heldAtFloor ? goalAdjustment : kcal - shownMaintenance }
    }

    /// Ages onboarding takes.
    public static let plausibleAge = 14...99

    /// A typed age. Nil until it is a whole number in `plausibleAge`, so "3" on the way to "30" means nothing yet.
    public static func age(typed text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces)).flatMap { plausibleAge.contains($0) ? $0 : nil }
    }

    /// A first calorie target: BMR × 1.5 (lightly active plus training), then the goal's pace
    /// (7,700 kcal per kg of weight change), rounded to 50 and kept above the floor.
    public static func startingBreakdown(
        sex: Sex?, weightKg: Double, heightCm: Double, age: Int, goal: Goal, ratePctPerWeek: Double
    ) -> StartingBreakdown {
        let resting = bmr(sex: sex, weightKg: weightKg, heightCm: heightCm, age: age)
        let maintenance = resting * StartingBreakdown.activity
        let dailyChange = weightKg * ratePctPerWeek / 100 * 7_700 / 7
        let rounded = Int(((maintenance + dailyChange) / 50).rounded()) * 50
        let floor = calorieFloor(sex: sex, weightKg: weightKg, heightCm: heightCm, age: age)
        return StartingBreakdown(
            bmr: Int(resting.rounded()), maintenance: Int(maintenance.rounded()), goalAdjustment: Int(dailyChange.rounded()),
            ratePctPerWeek: ratePctPerWeek, floor: floor, kcal: max(rounded, floor), heldAtFloor: rounded < floor)
    }

    public static func startingCalories(
        sex: Sex?, weightKg: Double, heightCm: Double, age: Int, goal: Goal, ratePctPerWeek: Double
    )
        -> Int
    {
        startingBreakdown(sex: sex, weightKg: weightKg, heightCm: heightCm, age: age, goal: goal, ratePctPerWeek: ratePctPerWeek)
            .kcal
    }

    /// Daily grams for the three macros: protein from g per kg, fat at 25% of calories, carbs the rest.
    public static func macroGrams(
        kcal: Int, proteinGPerKg: Double, weightKg: Double, fatG: Int? = nil
    )
        -> (protein: Int, carbs: Int, fat: Int)
    {
        let protein = proteinGPerKg * weightKg
        let fat = fatG.map(Double.init) ?? Double(kcal) * 0.25 / MealMath.kcalPerGram.fat
        let carbs =
            max(0, Double(kcal) - protein * MealMath.kcalPerGram.protein - fat * MealMath.kcalPerGram.fat)
            / MealMath.kcalPerGram.carbs
        return (Int(protein.rounded()), Int(carbs.rounded()), Int(fat.rounded()))
    }

    /// A daily water goal: 35 ml per kg, in whole glasses, 2 L without a weight. A rough guide, not a rule:
    /// food brings water too, and heat and training add to it.
    public static func waterMl(weightKg: Double?) -> Double {
        guard let weightKg, weightKg > 0 else { return 2000 }
        let glass = WaterLog.glassMl
        return min(max((weightKg * 35 / glass).rounded() * glass, 1500), 4500)
    }

    /// The grams of each macro for a day's target, and the calories they add up to.
    public struct MacroPlan: Sendable, Equatable {
        public var proteinG: Int
        public var carbsG: Int
        public var fatG: Int

        /// 4 kcal per gram of protein and carbs, 9 per gram of fat.
        public var kcal: Int { proteinG * 4 + carbsG * 4 + fatG * 9 }

        public init(proteinG: Int, carbsG: Int, fatG: Int) {
            self.proteinG = proteinG
            self.carbsG = carbsG
            self.fatG = fatG
        }
    }

    /// Whether the macros add up to the calorie target: within 2%, or how far over or under they are.
    public enum MacroFit: Sendable, Equatable {
        case adds
        case short(Int)
        case over(Int)
    }

    /// The grams a day's target means. Percent targets need no weight; gram targets need it for protein (per kg).
    /// Carbs are what calories are left after protein and fat unless the person typed them.
    public static func macroPlan(for target: NutritionTarget, weightKg: Double?) -> MacroPlan? {
        if let split = target.macroPercent { return percentPlan(kcal: target.kcal, split) }
        guard let weightKg else { return nil }
        let kcal = Double(target.kcal)
        let protein = target.proteinGPerKg * weightKg
        let fat = target.fatG.map(Double.init) ?? kcal * 0.25 / MealMath.kcalPerGram.fat
        let carbs =
            target.carbsG.map(Double.init)
            ?? max(0, kcal - protein * MealMath.kcalPerGram.protein - fat * MealMath.kcalPerGram.fat) / MealMath.kcalPerGram.carbs
        return MacroPlan(proteinG: Int(protein.rounded()), carbsG: Int(carbs.rounded()), fatG: Int(fat.rounded()))
    }

    /// Grams from shares of `kcal`.
    public static func percentPlan(kcal: Int, _ split: MacroSplit) -> MacroPlan {
        let k = Double(kcal)
        return MacroPlan(
            proteinG: Int((k * Double(split.protein) / 100 / MealMath.kcalPerGram.protein).rounded()),
            carbsG: Int((k * Double(split.carbs) / 100 / MealMath.kcalPerGram.carbs).rounded()),
            fatG: Int((k * Double(split.fat) / 100 / MealMath.kcalPerGram.fat).rounded()))
    }

    /// The split that grams already make of `kcal`, rounded to whole percents that add up to 100. Carbs left out are
    /// what's left after protein and fat. Nil without calories.
    public static func split(kcal: Int, proteinG: Int?, carbsG: Int?, fatG: Int?) -> MacroSplit? {
        guard kcal > 0 else { return nil }
        let k = Double(kcal)
        let protein = (Double(proteinG ?? 0) * MealMath.kcalPerGram.protein / k * 100).rounded()
        let fat = (Double(fatG ?? 0) * MealMath.kcalPerGram.fat / k * 100).rounded()
        let carbs = carbsG.map { (Double($0) * MealMath.kcalPerGram.carbs / k * 100).rounded() } ?? max(0, 100 - protein - fat)
        // Rounding can leave the three a point off 100: carbs take the difference.
        let fixedCarbs = max(0, carbs + (100 - protein - fat - carbs))
        return MacroSplit(protein: Int(protein), carbs: Int(fixedCarbs), fat: Int(fat))
    }

    /// Whether protein, carbs and fat add up to `kcal` (within 2%, and at least 10 kcal).
    public static func fit(_ plan: MacroPlan, kcal: Int) -> MacroFit {
        let off = plan.kcal - kcal
        let tolerance = max(10, Int((Double(kcal) * 0.02).rounded()))
        if abs(off) <= tolerance { return .adds }
        return off > 0 ? .over(off) : .short(-off)
    }

    /// Problems with percent shares: each at least 0, protein and fat above zero, and all adding up to 100.
    public static func percentProblems(_ split: MacroSplit) -> [String] {
        var problems: [String] = []
        let sum = split.protein + split.carbs + split.fat
        if sum != 100 { problems.append("Protein, carbs and fat need to add up to 100%. They add up to \(sum)%.") }
        if split.protein <= 0 || split.fat <= 0 || split.carbs < 0 {
            problems.append("Protein and fat need a share above 0%, and carbs can't be negative.")
        }
        return problems
    }

    /// A micronutrient's goal: the person's own, or the daily value.
    public static func microGoal(_ micro: Micronutrient, overrides: [String: Double]?) -> Double {
        overrides?[micro.rawValue] ?? micro.dailyValue
    }

    /// Why targets the person typed can't be saved: impossible numbers only. A low or unusual target is allowed
    /// (it's their call) and Div talks it through instead.
    public static func problems(kcal: Int, proteinG: Int, fatG: Int, waterMl: Int) -> [String] {
        var problems: [String] = []
        if kcal < 800 || kcal > 6000 { problems.append("Calories need to be between 800 and 6,000.") }
        if proteinG < 0 || proteinG > 400 { problems.append("Protein needs to be between 0 and 400 g.") }
        if fatG < 10 || fatG > 300 { problems.append("Fat needs to be between 10 and 300 g.") }
        if Double(proteinG) * MealMath.kcalPerGram.protein + Double(fatG) * MealMath.kcalPerGram.fat > Double(kcal) {
            problems.append("Protein and fat add up to more than the calories, leaving nothing for carbs.")
        }
        if waterMl < 500 || waterMl > 8000 { problems.append("Water needs to be between 0.5 and 8 L.") }
        return problems
    }

    /// The middle of the goal's protein range, in g per kg.
    public static func startingProtein(goal: Goal) -> Double {
        let range = WeeklyMath.proteinRange(for: goal)
        return rounded((range.lowerBound + range.upperBound) / 2, 1)
    }
}
