import Foundation
import Testing

@testable import AZModel

@Suite struct BodyScanTests {
    private func scan(_ seconds: Double, method: BodyScan.Method = .progressModel) -> BodyScan {
        BodyScan(
            takenAt: Date(timeIntervalSince1970: seconds), method: method, conditions: .init(camera: .front, lightEV: 6.5),
            frames: [.init(file: "00.heic", angle: 2), .init(file: "01.heic", angle: 178)], keyFrames: [.front: 0, .back: 1])
    }

    @Test func indexSurvivesEncodingNewestFirst() throws {
        var index = BodyScanIndex(scans: [scan(100), scan(300)])
        index.add(scan(200))
        #expect(index.scans.map(\.takenAt.timeIntervalSince1970) == [300, 200, 100])
        #expect(try BodyScanIndex.decoded(from: index.encoded()) == index)
    }

    @Test func addingTwiceReplacesAndRemoveForgets() {
        let one = scan(100)
        var index = BodyScanIndex(scans: [one])
        index.add(one)
        #expect(index.scans.count == 1)
        index.remove(one.id)
        #expect(index.scans.isEmpty)
    }

    @Test func aNewerMethodStillDecodes() throws {
        let index = BodyScanIndex(scans: [scan(100, method: .init(rawValue: "lidar"))])
        #expect(try BodyScanIndex.decoded(from: index.encoded()).scans[0].method.rawValue == "lidar")
    }

    @Test func brokenIndexThrows() {
        #expect(throws: (any Error).self) { try BodyScanIndex.decoded(from: Data("{".utf8)) }
    }

    @Test func keyFramesAndLight() {
        let one = scan(100)
        #expect(one.keyFrame(.back)?.file == "01.heic")
        #expect(one.keyFrame(.left) == nil)
        #expect(one.conditions.light == .indoor)
        #expect(BodyScan.Conditions(camera: .back, lightEV: nil).light == nil)
        #expect(BodyScan.Conditions(camera: .back, lightEV: 3).light == .dim)
    }
}
