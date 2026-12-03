import AZMath
import AZModel
import SwiftUI

/// Two scans at the same angle, side by side or under one slider. Turning one turns both.
struct CompareScansView: View {
    /// The newer scan to begin with. Nil is the latest.
    var scanID: UUID?

    @State private var earlierID: UUID?
    @State private var laterID: UUID?
    @State private var earlier = ScanPictures()
    @State private var later = ScanPictures()
    @State private var angle = 0.0
    @State private var isSlider = false
    @State private var divide = 0.5
    @State private var divideStart: Double?

    private var store: ScanStore { .shared }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Compare") {
                BackButton()
            } trailing: {
                Color.clear.frame(width: 44, height: 44)
            }
            if let pair {
                content(pair.0, pair.1)
            } else {
                Text("Comparing needs two scans.").font(.az(15)).foregroundStyle(AZColor.muted).frame(maxHeight: .infinity)
            }
        }
        .azScreen()
        .modifier(ScanShield())
        .onAppear(perform: pick)
    }

    private var pair: (BodyScan, BodyScan)? {
        guard let a = earlierID.flatMap(store.scan), let b = laterID.flatMap(store.scan) else { return nil }
        return (a, b)
    }

    /// The scan asked for (or the latest) against the oldest one, which shows the most change. The older goes left.
    private func pick() {
        guard pair == nil, store.scans.count > 1 else { return }
        let chosen = scanID.flatMap(store.scan) ?? store.scans[0]
        guard let other = store.scans.last(where: { $0.id != chosen.id }) else { return }
        let sorted = [chosen, other].sorted { $0.takenAt < $1.takenAt }
        earlierID = sorted[0].id
        laterID = sorted[1].id
    }

    private func content(_ a: BodyScan, _ b: BodyScan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Chip(title: "Side by Side", isOn: !isSlider) { isSlider = false }
                    Chip(title: "Slider", isOn: isSlider) { isSlider = true }
                }
                .padding(.top, 16)
                HStack {
                    dateMenu(a, selection: $earlierID, excluding: b.id)
                    Spacer()
                    dateMenu(b, selection: $laterID, excluding: a.id)
                }
                .padding(.top, 14)
                Group {
                    if isSlider {
                        slider(a, b)
                    } else {
                        HStack(spacing: 10) {
                            panel { ScanFigure(pictures: earlier, angle: angle) }
                            panel { ScanFigure(pictures: later, angle: angle) }
                        }
                        .modifier(ScanTurning(angle: $angle))
                    }
                }
                .frame(height: isSlider ? 440 : 330)
                .padding(.top, 10)
                ScanSidePicker(angle: $angle).padding(.top, 14)
                Text(isSlider ? "Drag the line to compare, or the body to turn it" : "Drag to Turn Both")
                    .font(.az(13, .semibold)).foregroundStyle(AZColor.faint).frame(maxWidth: .infinity).padding(.top, 8)

                let differences = ScanDifference.between(a, b)
                if !differences.isEmpty {
                    SectionHeader(title: "Not Quite the Same Conditions").padding(.top, 24)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(differences, id: \.self) { Text(Self.words($0, a, b)) }
                    }
                    .font(.az(15))
                    .padding(.top, 6)
                }
                ScanReminder().padding(.top, differences.isEmpty ? 24 : 12)
                Text("Both bodies are drawn at the same height. Look for shape, and use a tape for sizes.")
                    .font(.az(14)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            .padding(.horizontal, AZSpacing.gutter)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .task(id: a.id) { await earlier.load(a) }
        .task(id: b.id) { await later.load(b) }
    }

    private func panel(@ViewBuilder _ content: () -> some View) -> some View {
        content().padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AZColor.fill, in: .rect(cornerRadius: 28, style: .continuous))
    }

    /// The earlier scan left of the line and the later one right of it, at the same size and place.
    private func slider(_ a: BodyScan, _ b: BodyScan) -> some View {
        GeometryReader { geo in
            let x = geo.size.width * divide
            ZStack(alignment: .topLeading) {
                ScanFigure(pictures: earlier, angle: angle).padding(.vertical, 12)
                    .mask(alignment: .leading) { Rectangle().frame(width: x) }
                ScanFigure(pictures: later, angle: angle).padding(.vertical, 12)
                    .mask(alignment: .trailing) { Rectangle().frame(width: geo.size.width - x) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background(AZColor.fill, in: .rect(cornerRadius: 32, style: .continuous))
            .modifier(ScanTurning(angle: $angle))
            .overlay(alignment: .topLeading) {
                ZStack {
                    Rectangle().fill(AZColor.accent).frame(width: 3)
                    Image(systemName: "arrow.left.and.right").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(AZColor.accent, in: .rect(cornerRadius: 14, style: .continuous))
                }
                .frame(width: 48, height: geo.size.height)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            if divideStart == nil { divideStart = divide }
                            divide = min(max((divideStart ?? divide) + drag.translation.width / geo.size.width, 0.04), 0.96)
                        }
                        .onEnded { _ in divideStart = nil }
                )
                .offset(x: x - 24)
                .accessibilityElement()
                .accessibilityLabel("Line between \(a.day) and \(b.day)")
                .accessibilityValue("\(Int(divide * 100)) percent")
                .accessibilityAdjustableAction { direction in
                    divide = min(max(divide + (direction == .increment ? 0.1 : -0.1), 0.04), 0.96)
                }
            }
        }
    }

    private func dateMenu(_ scan: BodyScan, selection: Binding<UUID?>, excluding other: UUID) -> some View {
        Menu {
            Picker("Date", selection: selection) {
                ForEach(store.scans.filter { $0.id != other }) { option in
                    Text("\(option.takenAt.formatted(.dateTime.month(.abbreviated).day().year())), \(option.time)").tag(
                        UUID?.some(option.id))
                }
            }
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(scan.takenAt.formatted(.dateTime.month(.abbreviated).day().year())).font(.az(16, .heavy))
                    Text("\(scan.time) · \(scan.conditions.lightName) light").font(.az(12.5, .semibold)).foregroundStyle(AZColor.muted)
                }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(AZColor.muted)
            }
            .foregroundStyle(AZColor.ink)
            .monospacedDigit()
            .frame(minHeight: 44)
        }
    }

    private static func words(_ difference: ScanDifference, _ a: BodyScan, _ b: BodyScan) -> String {
        switch difference {
        case .timeOfDay: "Time of day: \(a.time) and \(b.time)"
        case .light: "Light: one was clearly brighter"
        case .camera: "Camera: \(a.conditions.cameraName.lowercased()) and \(b.conditions.cameraName.lowercased())"
        }
    }
}
