import Foundation

/// The four sides of a body scan, in the order the camera sees them when you turn to your right.
public enum ScanSide: String, Codable, Sendable, CaseIterable {
    case front, left, back, right

    /// Where the side sits in the turn, in degrees. 90 is the camera seeing the person's left side.
    public var angle: Double {
        switch self {
        case .front: 0
        case .left: 90
        case .back: 180
        case .right: 270
        }
    }
}

/// One body scan: the cut-out frames of a single turn, kept only on the phone that took it (D-042).
public struct BodyScan: Codable, Sendable, Equatable, Identifiable {
    /// How the scan was made. A struct, so a scan from a newer version (LiDAR) still decodes.
    public struct Method: RawRepresentable, Codable, Sendable, Hashable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        /// Cut-out photos of the turn, for looking only. Never a source of measurements.
        public static let progressModel = Method(rawValue: "progress_model")
    }

    public struct Frame: Codable, Sendable, Equatable {
        /// The image's file name inside the scan's folder.
        public var file: String
        /// Degrees turned, 0..<360. See `ScanSide.angle`.
        public var angle: Double

        public init(file: String, angle: Double) {
            self.file = file
            self.angle = angle
        }
    }

    public struct Conditions: Codable, Sendable, Equatable {
        public enum Camera: String, Codable, Sendable { case front, back }
        public enum Light: String, Codable, Sendable { case dim, indoor, bright }

        public var camera: Camera
        /// The light the camera measured, as an exposure value at ISO 100. Nil when it couldn't.
        public var lightEV: Double?

        public init(camera: Camera, lightEV: Double?) {
            self.camera = camera
            self.lightEV = lightEV
        }

        public var light: Light? {
            lightEV.map { $0 < 4.5 ? .dim : $0 < 9 ? .indoor : .bright }
        }
    }

    public var id: UUID
    public var takenAt: Date
    public var method: Method
    public var conditions: Conditions
    /// In order of angle.
    public var frames: [Frame]
    /// The index in `frames` of each side's key frame.
    public var keyFrames: [String: Int]

    public init(
        id: UUID = UUID(), takenAt: Date, method: Method = .progressModel, conditions: Conditions, frames: [Frame],
        keyFrames: [ScanSide: Int]
    ) {
        self.id = id
        self.takenAt = takenAt
        self.method = method
        self.conditions = conditions
        self.frames = frames
        self.keyFrames = Dictionary(uniqueKeysWithValues: keyFrames.map { ($0.key.rawValue, $0.value) })
    }

    public func keyFrame(_ side: ScanSide) -> Frame? {
        keyFrames[side.rawValue].flatMap { frames.indices.contains($0) ? frames[$0] : nil }
    }
}

/// The list of scans, as the JSON file beside them.
public struct BodyScanIndex: Codable, Sendable, Equatable {
    public static let currentVersion = 1
    public var version = currentVersion
    /// Newest first.
    public private(set) var scans: [BodyScan]

    public init(scans: [BodyScan] = []) {
        self.scans = scans.sorted { $0.takenAt > $1.takenAt }
    }

    public mutating func add(_ scan: BodyScan) {
        scans.removeAll { $0.id == scan.id }
        scans.append(scan)
        scans.sort { $0.takenAt > $1.takenAt }
    }

    public mutating func remove(_ id: UUID) {
        scans.removeAll { $0.id == id }
    }

    public func encoded() throws -> Data { try Self.encoder.encode(self) }
    public static func decoded(from data: Data) throws -> Self { try decoder.decode(Self.self, from: data) }

    /// Shared with each scan's own `scan.json`, which the index can be rebuilt from.
    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return encoder
    }

    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
