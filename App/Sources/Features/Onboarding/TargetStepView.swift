import AZMath
import AZModel
import SwiftUI

/// Step 4: the starting calorie target with its working, from the answers so far. The same math is saved when
/// onboarding finishes (`Targets.startingBreakdown`, D-010), so what's shown is what the person gets. A binding, so
/// it always reads the latest answers rather than a copy taken when the step was built.
struct TargetStepView: View {
    @Binding var answers: OnboardingAnswers
    var onContinue: () -> Void = {}

    var body: some View {
        let profile = answers.profile
        let b = Targets.startingBreakdown(
            sex: answers.sex, weightKg: answers.weightKg, heightCm: answers.heightCm, age: answers.age, goal: answers.goal,
            ratePctPerWeek: profile.targetRatePctPerWeek)
        let macros = Targets.macroGrams(
            kcal: b.kcal, proteinGPerKg: Targets.startingProtein(goal: answers.goal), weightKg: answers.weightKg)
        VStack(spacing: 0) {
            StepHeader(progress: 0.8, trailing: "Skip", onTrailing: onContinue)
            FittedPage { tight in working(b, macros, tight: tight) }
            PrimaryButton(title: "Continue", trailingImage: "arrow.right", action: onContinue).padding(.vertical, 8)
        }
        .padding(.horizontal, 20)
        .azScreen()
    }

    private func working(
        _ b: Targets.StartingBreakdown, _ macros: (protein: Int, carbs: Int, fat: Int), tight: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            StepTitle(step: 4, title: "Your Starting Target").padding(.top, tight ? 8 : 22)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(b.kcal.grouped).font(.az(tight ? 44 : 64, .heavy)).tracking(tight ? -1.7 : -2.5).monospacedDigit()
                    .lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xLarge)
                Text("kcal a Day").font(.az(17, .bold)).foregroundStyle(AZColor.muted)
            }
            .padding(.horizontal, 4)
            .padding(.top, tight ? 2 : 14)

            HStack(spacing: 8) {
                macro("Protein", macros.protein, tight: tight)
                macro("Carbs", macros.carbs, tight: tight)
                macro("Fat", macros.fat, tight: tight)
            }
            .padding(.top, tight ? 6 : 10)

            SectionLabel(text: "How I Got There").padding(.horizontal, 4).padding(.top, tight ? 8 : 20)
            HairlineStack {
                row(
                    "Resting Burn", "\(b.bmr.grouped) kcal",
                    note: answers.sex == nil ? "From your age, height and weight" : "From your age, height, weight and sex",
                    tight: tight)
                row(
                    "Maintenance", "\(b.shownMaintenance.grouped) kcal",
                    note: "Keeps your weight steady: resting burn plus daily life and training", tight: tight)
                row(goalTitle(b), signed(b.shownAdjustment), note: goalNote(b), tight: tight)
                if b.heldAtFloor {
                    row("Held at Your Floor", "\(b.kcal.grouped) kcal", note: "I'll never set your target below this", tight: tight)
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, tight ? 0 : 4)

            DivNote(
                title: "A Starting Point",
                message: "After 2 to 3 weeks of weigh-ins I'll check this against your scale and adjust it.",
                tone: .settled
            )
            .padding(.top, tight ? 8 : 14)
        }
    }

    private func macro(_ name: String, _ grams: Int, tight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.az(13, .semibold)).foregroundStyle(AZColor.muted)
            Text("\(grams) g").font(.az(18, .heavy)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .frame(minHeight: tight ? 52 : 64)
        .background(AZColor.fill, in: .rect(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func row(_ title: String, _ value: String, note: String, tight: Bool) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.az(15.5, .bold))
                Text(note).font(.az(13.5)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(value).font(.az(16, .bold)).monospacedDigit().fixedSize()
        }
        .padding(.vertical, tight ? 4 : 8)
        .frame(minHeight: tight ? 44 : 56)
        .accessibilityElement(children: .combine)
    }

    private func goalTitle(_ b: Targets.StartingBreakdown) -> String {
        b.ratePctPerWeek < 0 ? "To Lose Weight" : b.ratePctPerWeek > 0 ? "To Gain Weight" : "To Hold Your Weight"
    }

    /// "About 0.9 lb a week (0.5% of your weight)"
    private func goalNote(_ b: Targets.StartingBreakdown) -> String {
        guard b.ratePctPerWeek != 0 else { return "No change for a recomp: eat at maintenance" }
        let kg = abs(answers.weightKg * b.ratePctPerWeek / 100)
        let amount =
            answers.units.bodyWeight == .kg
            ? String(format: "%.1f kg", kg) : String(format: "%.1f lb", kg * UnitSystem.poundsPerKg)
        return "About \(amount) a week (\(String(format: "%g", abs(b.ratePctPerWeek)))% of your weight)"
    }

    private func signed(_ kcal: Int) -> String {
        kcal == 0 ? "0 kcal" : "\(kcal < 0 ? "-" : "+")\(abs(kcal).grouped) kcal"
    }
}
