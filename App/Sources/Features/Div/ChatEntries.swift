import AZModel
import AZStore
import AZSync
import SwiftUI

/// The messages of a conversation with Div, with a card for each change under its reply. Used by the Div screen and by
/// Ask Div during a workout.
struct ChatEntries: View {
    var entries: [ChatSession.Entry]

    @Environment(AppEnvironment.self) private var environment
    @State private var problem: String?

    var body: some View {
        ForEach(entries) { entry in
            switch entry.kind {
            case .mine(let text):
                mine(text)
            case .div(let reply):
                DivSays(text: reply.reply, time: entry.date)
                ForEach(Array(reply.changes.enumerated()), id: \.offset) { i, checked in
                    if checked.verdict != .refuse {
                        changeCard(checked, id: i < reply.saved.count ? reply.saved[i] : nil)
                    }
                }
            case .problem(let text):
                Text(text).font(.az(13.5)).foregroundStyle(AZColor.muted).frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            case .stopped:
                Text("Stopped").font(.az(13.5)).foregroundStyle(AZColor.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        if let problem {
            Text(problem).font(.az(13.5)).foregroundStyle(AZColor.muted).frame(maxWidth: .infinity)
        }
        if environment.chat.isWaiting {
            HStack(spacing: 8) {
                DivAvatar(size: 26, mood: .side)
                Text("Thinking…").font(.az(14, .medium)).foregroundStyle(AZColor.faint)
            }
        }
    }

    private func mine(_ text: String) -> some View {
        Text(text)
            .font(.az(15.5))
            .foregroundStyle(AZColor.buttonInk)
            .padding(.vertical, 11)
            .padding(.horizontal, 16)
            .background(
                AZColor.button,
                in: UnevenRoundedRectangle(
                    topLeadingRadius: 22, bottomLeadingRadius: 22, bottomTrailingRadius: 6, topTrailingRadius: 22, style: .continuous)
            )
            .frame(maxWidth: 262, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// A change Div made (lavender, with Undo) or suggests (neutral, with Approve). The buttons act on the saved
    /// change, which syncs back from the Mac after the reply.
    private func changeCard(_ checked: Checked<Proposal>, id: UUID?) -> some View {
        let status = id.flatMap(changeStatus) ?? (checked.verdict == .apply ? .applied : .proposed)
        let applied = status == .applied || status == .approved
        let summary = checked.item.change.summary
        return HStack(spacing: 12) {
            Image(systemName: Self.icon(checked.item.change))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(applied ? .white : AZColor.muted)
                .frame(width: 36, height: 36)
                .background(applied ? AZColor.accent : AZColor.track, in: .rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(summary.title).font(.az(14.5, .bold))
                Text(Self.detail(summary.detail, status)).font(.az(13)).foregroundStyle(applied ? AZColor.divMuted : AZColor.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let id {
                switch status {
                case .applied, .approved:
                    Button("Undo") { act(id) { try environment.store.undo(id) } }
                        .font(.az(13.5, .bold)).foregroundStyle(AZColor.divInk).buttonStyle(.plain)
                case .proposed:
                    Button("Approve") { act(id) { try environment.store.approve(id, today: Day.string(.now)) } }
                        .font(.az(13.5, .bold)).foregroundStyle(AZColor.ink).buttonStyle(.plain)
                case .declined, .undone:
                    EmptyView()
                }
            }
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .background(applied ? AZColor.divTint : AZColor.fill, in: .rect(cornerRadius: 20, style: .continuous))
    }

    private func changeStatus(_ id: UUID) -> DivChange.Status? {
        _ = environment.revision  // read so the card updates after Undo, Approve or a sync
        return try? environment.store.divChange(id)?.status
    }

    private static func detail(_ detail: String, _ status: DivChange.Status) -> String {
        switch status {
        case .applied, .approved: detail
        case .proposed: "Suggested · \(detail)"
        case .undone: "Undone · \(detail)"
        case .declined: "Not now · \(detail)"
        }
    }

    /// Fetches the change from the Mac if it hasn't arrived yet, then acts on it.
    private func act(_ id: UUID, _ action: @escaping () throws -> Void) {
        Task {
            if (try? environment.store.divChange(id)) == nil { try? await environment.bridge.sync() }
            do {
                try action()
            } catch {
                problem = "Couldn't do that: \(error)"
            }
            environment.changed()
        }
    }

    private static func icon(_ change: PlanChange) -> String {
        switch change {
        case .swapExercise: "arrow.left.arrow.right"
        case .addExercise: "plus"
        case .removeExercise: "minus"
        case .reorderExercises: "arrow.up.arrow.down"
        case .moveSession: "calendar"
        case .setLoad, .setPrescription, .setTargetRIR: "scalemass"
        case .renameMeal: "fork.knife"
        case .addCustomExercise: "plus"
        case .changeVolume: "chart.bar"
        case .scheduleDeload: "arrow.down.right"
        case .setCalorieTarget, .setProteinTarget: "fork.knife"
        }
    }
}

/// Something Div says in a conversation, under its name.
struct DivSays: View {
    var text: String
    var time: Date?

    var body: some View {
        HStack(spacing: 8) {
            DivAvatar(size: 26)
            Text("Div").font(.az(14, .bold))
            if let time { Text(time, format: .dateTime.hour().minute()).font(.az(13, .medium)).foregroundStyle(AZColor.faint) }
        }
        Text(text).font(.az(15.5)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }
}
