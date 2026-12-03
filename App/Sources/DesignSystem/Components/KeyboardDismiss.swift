import SwiftUI
import UIKit

extension View {
    /// Tapping anywhere but a text field puts the keyboard away. The tap still reaches what's under it, so a button
    /// works on the first tap.
    func dismissesKeyboardOnTap() -> some View { background { KeyboardTapCatcher().accessibilityHidden(true) } }
}

extension View {
    /// Tapping into a number field selects the number, so typing replaces it instead of adding digits to it.
    func selectsNumbersOnFocus() -> some View {
        onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField, [.numberPad, .decimalPad].contains(field.keyboardType) else { return }
            // After the tap has placed its cursor.
            Task { field.selectAll(nil) }
        }
    }
}

/// The row above a number pad, which has no return key of its own: a single Done button.
struct KeyboardDoneBar<Leading: View>: View {
    var onDone: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack {
            leading
            Spacer()
            PillButton(title: "Done", style: .accent, height: 44, action: onDone)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        // Reaches behind the keyboard's rounded corners.
        .background { AZColor.background.padding(.bottom, -40) }
        .overlay(alignment: .top) { Rectangle().fill(AZColor.hairline).frame(height: 1) }
    }
}

/// A tap recognizer on the window that only listens: it never takes a touch from what's under it, and ignores touches
/// in text fields, so moving from one field to the next keeps the keyboard up.
private struct KeyboardTapCatcher: UIViewRepresentable {
    func makeUIView(context: Context) -> CatcherView { CatcherView() }
    func updateUIView(_ view: CatcherView, context: Context) {}
    static func dismantleUIView(_ view: CatcherView, coordinator: ()) { view.detach() }

    final class CatcherView: UIView, UIGestureRecognizerDelegate {
        private lazy var tap: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.cancelsTouchesInView = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            return tap
        }()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(tap)
        }

        func detach() { tap.view?.removeGestureRecognizer(tap) }

        @objc private func tapped() { window?.endEditing(true) }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextField || current is UITextView { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }
    }
}
