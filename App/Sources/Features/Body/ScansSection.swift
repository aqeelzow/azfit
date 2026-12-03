import AZModel
import SwiftUI

/// Body scans on the Progress page: the ones taken, a new one, and Compare.
struct ScansSection: View {
    @Environment(Router.self) private var router

    private var store: ScanStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Scans", note: store.scans.isEmpty ? nil : "Only on This iPhone")
            if let problem = store.problem {
                Text(problem).font(.az(15)).foregroundStyle(AZColor.muted).padding(.top, 8)
            } else if store.scans.isEmpty {
                Text("No scans yet. Turn once in front of your phone and see yourself from every side, then compare dates.")
                    .font(.az(15)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(store.scans) { scan in
                            Button {
                                router.push(.scan(scan.id))
                            } label: {
                                ScanThumbnail(scan: scan)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .padding(.top, 10)
            }
            HStack(spacing: 8) {
                PillButton(title: "New Scan", systemImage: "viewfinder", style: .fill, height: 40) { router.present(.scan) }
                if store.scans.count > 1 {
                    PillButton(title: "Compare", style: .dark, height: 40) { router.push(.compareScans(nil)) }
                }
            }
            .padding(.top, 14)
        }
        .modifier(ScanShield())
        .onAppear { if store.problem != nil { store.load() } }
    }
}

/// A scan's front, with its date.
private struct ScanThumbnail: View {
    var scan: BodyScan
    @State private var image: CGImage?

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            }
            .frame(width: 104, height: 150)
            .padding(.vertical, 8)
            .background(AZColor.fill, in: .rect(cornerRadius: 22, style: .continuous))
            Text(scan.day).font(.az(14, .bold)).foregroundStyle(AZColor.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scan from \(scan.day), \(scan.time)")
        .task(id: scan.id) {
            let scan = scan
            image = await Task.detached { scan.keyFrame(.front).flatMap { ScanFiles.image($0, of: scan.id, maxPixels: 480) } }.value
        }
    }
}
