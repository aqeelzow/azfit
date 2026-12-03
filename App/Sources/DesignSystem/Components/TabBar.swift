import SwiftUI

/// The custom tab bar: four tabs around a notch that holds the purple quick add button. When quick add is open the
/// plus turns into a close button. Design: the `nav()` macro in design/source/build.py.
struct TabBar: View {
    @Binding var selection: Router.Tab
    var isQuickAddOpen: Bool
    var onQuickAdd: () -> Void
    var onSelect: (Router.Tab) -> Void

    static let height: CGFloat = 112

    var body: some View {
        // Liquid glass: the tabs and the quick add button are floating glass that blends where they meet, and the
        // content scrolls behind them.
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    ForEach(Self.tabs, id: \.tab) { item in
                        tabButton(item).frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 6)
                .frame(height: 66)
                .glassEffect(.regular, in: .capsule)

                Button(action: onQuickAdd) {
                    Image(systemName: isQuickAddOpen ? "xmark" : "plus")
                        .font(.system(size: 24, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white)
                        .frame(width: 66, height: 66)
                        .glassEffect(.regular.tint(AZColor.accent).interactive(), in: .rect(cornerRadius: 24, style: .continuous))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isQuickAddOpen ? "Close" : "Quick add")
            }
            .padding(.horizontal, 16)
        }
        .frame(height: Self.height, alignment: .bottom)
        // Clear of the home indicator.
        .padding(.bottom, 34)
    }

    private func tabButton(_ item: TabItem) -> some View {
        let isOn = selection == item.tab && !isQuickAddOpen
        return Button {
            onSelect(item.tab)
        } label: {
            Image(systemName: item.systemImage)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(isOn ? AZColor.ink : AZColor.faint)
                .frame(height: 52)
                .overlay(alignment: .bottom) {
                    if isOn {
                        Capsule().fill(AZColor.accent).frame(width: 16, height: 4).offset(y: 4)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private struct TabItem {
        var tab: Router.Tab
        var systemImage: String
        var label: String
        /// Distance of the tab's center from the bar's center, from the design's 390 pt layout.
        var offset: CGFloat
    }

    private static let tabs = [
        TabItem(tab: .home, systemImage: "house", label: "Home", offset: -148),
        TabItem(tab: .train, systemImage: "dumbbell", label: "Train", offset: -78),
        TabItem(tab: .eat, systemImage: "fork.knife", label: "Eat", offset: 78),
        TabItem(tab: .body, systemImage: "person", label: "Body", offset: 148),
    ]
}

/// The Monday-to-Sunday strip on Home and Train: done days are lavender with a check, a missed day is struck
/// through, today is near-black, and a day Div moved a session to carries the Div mark. A day with a session planned
/// has a short purple bar under it, and the selected day is outlined.
struct WeekStrip: View {
    enum Day {
        case done, open, missed, today, movedByDiv
    }

    var days: [(letter: String, date: Int, state: Day)] = [
        ("M", 16, .done), ("T", 17, .done), ("W", 18, .open), ("T", 19, .done), ("F", 20, .missed), ("S", 21, .today),
        ("S", 22, .movedByDiv),
    ]
    /// The session planned on each day, Monday to Sunday. Nil is a rest day.
    var sessions: [String?] = ["Push", "Pull", nil, "Legs", "Upper", nil, "Full body"]
    /// The day picked, by its index Monday to Sunday.
    var selected: Int?
    /// Tapping a day, by its index Monday to Sunday. Nil leaves the strip for show.
    var onTap: ((Int) -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                if index > 0 { Spacer(minLength: 0) }
                VStack(spacing: 6) {
                    Text(day.letter)
                        .font(.az(12, .semibold))
                        .foregroundStyle(day.state == .today ? AZColor.ink : AZColor.muted)
                    let session = sessions.indices.contains(index) ? sessions[index] : nil
                    Group {
                        if let onTap {
                            Button {
                                onTap(index)
                            } label: {
                                cell(day.date, day.state, session: session)
                            }
                            .buttonStyle(.plain)
                        } else {
                            cell(day.date, day.state, session: session)
                        }
                    }
                    .overlay {
                        if selected == index {
                            RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(AZColor.accent, lineWidth: 2)
                                .padding(-4)
                        }
                    }
                    .accessibilityAddTraits(selected == index ? .isSelected : [])
                    Capsule().fill(session == nil ? Color.clear : AZColor.accent).frame(width: 16, height: 4)
                        .padding(.top, 2)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ date: Int, _ state: Day, session: String?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Group {
            switch state {
            case .done:
                Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(AZColor.accent)
                    .frame(width: 42, height: 44).background(AZColor.divTint, in: shape)
            case .open, .movedByDiv:
                Text("\(date)").foregroundStyle(AZColor.muted).frame(width: 42, height: 44).background(AZColor.fill, in: shape)
            case .missed:
                Text("\(date)").strikethrough().foregroundStyle(AZColor.faint).frame(width: 42, height: 44)
                    .overlay(shape.strokeBorder(AZColor.hairline, lineWidth: 1.5))
            case .today:
                Text("\(date)").foregroundStyle(AZColor.buttonInk).frame(width: 42, height: 44).background(AZColor.button, in: shape)
            }
        }
        .font(.az(14, .bold))
        .monospacedDigit()
        .overlay(alignment: .bottomTrailing) {
            if state == .movedByDiv { DivMark(size: 16).offset(x: 5, y: 5) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [accessibility(date, state, session: session), session.map { "\($0) planned" }]
                .compactMap { $0 }.joined(separator: ", "))
    }

    private func accessibility(_ date: Int, _ state: Day, session: String?) -> String {
        switch state {
        case .done: "\(date), done"
        case .open: session == nil ? "\(date), rest day" : "\(date)"
        case .missed: "\(date), missed"
        case .today: "\(date), today"
        case .movedByDiv: "\(date), session moved here by Div"
        }
    }
}
