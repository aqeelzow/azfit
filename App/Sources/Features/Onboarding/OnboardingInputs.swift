import AZMath
import AZModel
import SwiftUI

/// Height on wheels: feet and inches, from 3′ 11″ to 7′ 6″ (the onboarding limits of 120 to 230 cm).
struct HeightPicker: View {
    @Binding var cm: Double
    @Environment(\.dismiss) private var dismiss

    private static let inchesRange = Int((120 / UnitSystem.cmPerInch).rounded(.up))...Int(230 / UnitSystem.cmPerInch)

    private var totalInches: Int {
        min(max(Int((cm / UnitSystem.cmPerInch).rounded()), Self.inchesRange.lowerBound), Self.inchesRange.upperBound)
    }

    var body: some View {
        let feet = Binding<Int>(
            get: { totalInches / 12 },
            set: { set(feet: $0, inches: totalInches % 12) })
        let inches = Binding<Int>(
            get: { totalInches % 12 },
            set: { set(feet: totalInches / 12, inches: $0) })
        VStack(spacing: 0) {
            HStack {
                Text("Height").font(.az(17, .heavy))
                Spacer()
                PillButton(title: "Done", style: .dark) { dismiss() }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            HStack(spacing: 0) {
                Picker("Feet", selection: feet) {
                    ForEach(3...7, id: \.self) { Text("\($0) ft").tag($0) }
                }
                Picker("Inches", selection: inches) {
                    ForEach(0...11, id: \.self) { Text("\($0) in").tag($0) }
                }
            }
            .pickerStyle(.wheel)
            .padding(.horizontal, 12)
        }
        .azScreen()
    }

    private func set(feet: Int, inches: Int) {
        let total = min(max(feet * 12 + inches, Self.inchesRange.lowerBound), Self.inchesRange.upperBound)
        cm = Double(total) * UnitSystem.cmPerInch
    }
}

/// The boxes on About You that take typing. One focus for the page, so there is one keyboard Done button.
enum AboutField: Hashable { case age, weight, weightPounds }

extension View {
    /// The filled box a stepper's value sits in. One width, so the minus and plus buttons line up down the page.
    func stepperValueBox() -> some View { modifier(StepperValueBox()) }
}

private struct StepperValueBox: ViewModifier {
    @ScaledMetric private var width: CGFloat = 132

    func body(content: Content) -> some View {
        content
            .font(.az(16, .bold))
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(width: min(width, 150))
            .frame(minHeight: 40)
            .background(AZColor.fill, in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
    }
}

/// A number field as wide as what it shows (the text, or the hint while empty), so it centres with its unit.
private struct HuggingField: View {
    @Binding var text: String
    var hint: String
    var field: AboutField
    var focus: FocusState<AboutField?>.Binding
    var keyboard: UIKeyboardType

    var body: some View {
        Text(text.isEmpty ? hint : text)
            .fixedSize()
            .hidden()
            // Room for the cursor.
            .padding(.horizontal, 3)
            .frame(minWidth: 16, minHeight: 40)
            .overlay {
                TextField("", text: $text, prompt: Text(hint).foregroundStyle(AZColor.faint))
                    .keyboardType(keyboard)
                    .multilineTextAlignment(.center)
                    .focused(focus, equals: field)
            }
    }
}

/// Age typed in years. A number outside 14 to 99 is ignored until it is inside. Tapping in clears the box, with the
/// current age as a hint; leaving it empty keeps that age.
struct AgeField: View {
    @Binding var age: Int
    var focus: FocusState<AboutField?>.Binding

    @State private var text = ""
    /// The age when typing started, kept whenever what's typed isn't an age ("150" must not leave 15 behind).
    @State private var before = 0

    private var focused: Bool { focus.wrappedValue == .age }

    var body: some View {
        HuggingField(text: $text, hint: "\(age)", field: .age, focus: focus, keyboard: .numberPad)
            .stepperValueBox()
            .onTapGesture { focus.wrappedValue = .age }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Age")
            .onAppear { text = "\(age)" }
            .onChange(of: age) { if !focused { text = "\(age)" } }
            .onChange(of: focused) {
                if focused { before = age }
                text = focused ? "" : "\(age)"
            }
            .onChange(of: text) { if focused { age = Targets.age(typed: text) ?? before } }
    }
}

/// Body weight typed in the person's units: one box for kilograms or pounds, or stone and pounds for British. A
/// number that isn't a plausible body weight is ignored until it is one. Tapping in clears the box, with the current
/// weight as a hint; leaving it empty keeps that weight.
struct BodyWeightField: View {
    @Binding var kg: Double
    var units: UnitSystem
    var focus: FocusState<AboutField?>.Binding

    @State private var main = ""
    @State private var pounds = ""

    private var focused: Bool { focus.wrappedValue == .weight || focus.wrappedValue == .weightPounds }

    var body: some View {
        HStack(spacing: 2) {
            box($main, hint: hints.main, field: .weight)
            unit(units.bodyWeight == .stone ? "st" : units.bodyWeight.rawValue)
            if units.bodyWeight == .stone {
                box($pounds, hint: hints.pounds, field: .weightPounds).padding(.leading, 3)
                unit("lb").onTapGesture { focus.wrappedValue = .weightPounds }
            }
        }
        .stepperValueBox()
        .onTapGesture { focus.wrappedValue = .weight }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Weight")
        .onAppear(perform: fill)
        // The steppers change it from outside: show the new number unless the person is typing.
        .onChange(of: kg) { if !focused { fill() } }
        .onChange(of: units) { fill() }
        .onChange(of: focused) {
            if focused {
                main = ""
                pounds = ""
            } else {
                fill()
            }
        }
    }

    private var hints: (main: String, pounds: String) { units.bodyWeightFields(kg) }

    private func unit(_ name: String) -> some View {
        Text(name).font(.az(14, .bold)).foregroundStyle(AZColor.muted).frame(minHeight: 40).contentShape(.rect)
    }

    private func box(_ text: Binding<String>, hint: String, field: AboutField) -> some View {
        HuggingField(text: text, hint: hint, field: field, focus: focus, keyboard: .decimalPad)
            .onChange(of: text.wrappedValue) {
                guard focused else { return }
                // Only the pounds typed: the stone shown as a hint stays.
                let stone = main.isEmpty && !pounds.isEmpty ? hints.main : main
                if let value = units.bodyWeightKg(typed: stone, pounds: pounds) { kg = value }
            }
    }

    private func fill() {
        let fields = units.bodyWeightFields(kg)
        main = fields.main
        pounds = fields.pounds
    }
}
