import AZModel
import SwiftUI

/// One body scan: drag to turn it, when and how it was taken, compare and delete. No numbers about the body come
/// from it (D-042). Numbers come from the tape.
struct ScanView: View {
    var scanID: UUID

    @Environment(Router.self) private var router
    @State private var pictures = ScanPictures()
    @State private var angle = 0.0
    @State private var confirmDelete = false
    @State private var problem: String?

    private var store: ScanStore { .shared }

    var body: some View {
        let scan = store.scan(scanID)
        VStack(spacing: 0) {
            TopBar(title: scan.map { "Scan · \($0.day)" } ?? "Scan") {
                BackButton()
            } trailing: {
                IconButton(systemImage: "trash", label: "Delete Scan") { confirmDelete = true }.disabled(scan == nil)
            }
            if let scan {
                content(scan)
            } else {
                Text(store.problem ?? "This scan was deleted.").font(.az(15)).foregroundStyle(AZColor.muted)
                    .padding(AZSpacing.gutter)
                    .frame(maxHeight: .infinity)
            }
        }
        .azScreen()
        .modifier(ScanShield())
        .confirmationDialog("Delete this scan?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Scan", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It's only on this iPhone, so it can't be brought back.")
        }
    }

    private func content(_ scan: BodyScan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ScanFigure(pictures: pictures, angle: angle)
                    .padding(.vertical, 12)
                    .frame(height: 440)
                    .background(AZColor.fill, in: .rect(cornerRadius: 32, style: .continuous))
                    .modifier(ScanTurning(angle: $angle))
                    .padding(.top, 16)
                ScanSidePicker(angle: $angle).padding(.top, 14)
                Text("Drag to Turn").font(.az(13, .semibold)).foregroundStyle(AZColor.faint).frame(maxWidth: .infinity).padding(.top, 8)

                if store.scans.count > 1 {
                    PrimaryButton(title: "Compare") { router.push(.compareScans(scan.id)) }.padding(.top, 16)
                }
                if let problem { Text(problem).font(.az(14)).foregroundStyle(AZColor.lagging).padding(.top, 10) }

                SectionHeader(title: "How It Was Taken").padding(.top, 24)
                HairlineStack {
                    row("Date", scan.takenAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year()))
                    row("Time", scan.time)
                    row("Light", scan.conditions.lightName)
                    row("Camera", scan.conditions.cameraName)
                }
                ScanReminder().padding(.top, 12)

                SectionHeader(title: "For Looking, Not Measuring").padding(.top, 24)
                Text("This is your turn as cut-out photos, all at the same height. Sizes come from a tape.")
                    .font(.az(14)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                PillButton(title: "Tape Measurements", style: .fill) { router.push(.measurements) }.padding(.top, 12)
                Label("Only on This iPhone", systemImage: "lock").font(.az(13, .semibold)).foregroundStyle(AZColor.muted).padding(.top, 20)
            }
            .padding(.horizontal, AZSpacing.gutter)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .task(id: scan.id) { await pictures.load(scan) }
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).font(.az(15)).foregroundStyle(AZColor.muted)
            Spacer()
            Text(value).font(.az(15, .bold)).monospacedDigit()
        }
        .frame(height: 44)
        .accessibilityElement(children: .combine)
    }

    private func delete() {
        do {
            try store.delete(scanID)
            // Comparisons of it may be underneath.
            router.path.removeAll { $0 == .scan(scanID) || $0 == .compareScans(scanID) }
        } catch {
            problem = "Couldn't delete it: \(error.localizedDescription)"
        }
    }
}
