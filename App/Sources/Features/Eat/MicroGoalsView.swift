import AZMath
import AZModel
import SwiftUI

/// The micronutrient goals, each one the person's own or the daily value. Clear a box to go back to the daily value.
struct MicroGoalsView: View {
    @Binding var goals: [String: Double]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Micronutrient goals").font(.az(20, .heavy))
                Spacer()
                PillButton(title: "Done", style: .dark) { dismiss() }
            }
            Text("Leave a box empty for the daily value.").font(.az(14)).foregroundStyle(AZColor.muted)
            ScrollView {
                HairlineStack {
                    ForEach(Micronutrient.allCases) { micro in row(micro) }
                }
            }
            .scrollIndicators(.hidden)
            PillButton(title: "Reset all to daily values", style: .fill) { goals = [:] }
        }
        .padding(20)
        .azScreen()
    }

    private func row(_ micro: Micronutrient) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(micro.title).font(.az(15.5, .bold))
                Text(micro.isLimit ? "Keep under" : "Goal").font(.az(13)).foregroundStyle(AZColor.muted)
            }
            Spacer(minLength: 8)
            TextField(
                "", text: binding(micro),
                prompt: Text(Self.trimmed(Targets.microGoal(micro, overrides: nil))).foregroundStyle(AZColor.faint)
            )
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .font(.az(16, .bold))
            .monospacedDigit()
            .frame(width: 90)
            Text(micro.unit).font(.az(14, .semibold)).foregroundStyle(AZColor.muted).frame(width: 30, alignment: .leading)
        }
        .frame(minHeight: 56)
    }

    private func binding(_ micro: Micronutrient) -> Binding<String> {
        Binding(
            get: { goals[micro.rawValue].map(Self.trimmed) ?? "" },
            set: { text in
                if let value = Double(text.replacingOccurrences(of: ",", with: ".")), value > 0 {
                    goals[micro.rawValue] = value
                } else {
                    goals[micro.rawValue] = nil
                }
            })
    }

    private static func trimmed(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))" : String(format: "%g", value)
    }
}
