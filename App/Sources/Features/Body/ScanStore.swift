import AZModel
import CoreGraphics
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// The person's body scans, kept on this iPhone only (D-042): a folder for each scan and a JSON index, encrypted while
/// the phone is locked, left out of iCloud and device backups, and never in the database the Mac syncs.
@MainActor
@Observable
final class ScanStore {
    static let shared = ScanStore()

    /// Newest first.
    private(set) var scans: [BodyScan] = []
    /// Why the scans can't be shown. Nil when they can.
    private(set) var problem: String?

    private init() { load() }

    func load() {
        do {
            scans = try ScanFiles.readIndex().scans
            problem = nil
        } catch {
            problem = "Couldn't read your scans. Unlock your iPhone and open this page again."
        }
    }

    func scan(_ id: UUID) -> BodyScan? { scans.first { $0.id == id } }

    /// Takes in a scan whose images are already in its partial folder.
    func add(_ scan: BodyScan) throws {
        var index = try ScanFiles.readIndex()
        try ScanFiles.commit(scan)
        index.add(scan)
        try ScanFiles.write(index)
        scans = index.scans
        problem = nil
    }

    /// Deletes a scan's images for good.
    func delete(_ id: UUID) throws {
        var index = try ScanFiles.readIndex()
        try ScanFiles.remove(id)
        index.remove(id)
        try ScanFiles.write(index)
        scans = index.scans
    }
}

/// The scans' files. Safe off the main actor: each call works on its own folder, and the index is only written by `ScanStore`.
nonisolated enum ScanFiles {
    private static let indexName = "index.json"
    private static let scanName = "scan.json"

    /// Makes the folder if needed. The protection and backup rules are set again each time, so they can't be lost.
    static func root() throws -> URL {
        var url = URL.applicationSupportDirectory.appending(path: "BodyScans", directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url
    }

    static func folder(_ id: UUID) throws -> URL { try root().appending(path: id.uuidString, directoryHint: .isDirectory) }

    /// Where a scan's images go until all of them are written.
    static func partialFolder(_ id: UUID) throws -> URL {
        try root().appending(path: ".partial-\(id.uuidString)", directoryHint: .isDirectory)
    }

    static func makePartialFolder(_ id: UUID) throws -> URL {
        // Anything partial was left by a scan that never finished.
        clearPartials()
        let url = try partialFolder(id)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        return url
    }

    static func clearPartials() {
        guard let root = try? root(), let items = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        else { return }
        for item in items where item.lastPathComponent.hasPrefix(".partial-") { try? FileManager.default.removeItem(at: item) }
    }

    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func commit(_ scan: BodyScan) throws {
        let partial = try partialFolder(scan.id)
        try write(BodyScanIndex.encoder.encode(scan), to: partial.appending(path: scanName))
        try FileManager.default.moveItem(at: partial, to: folder(scan.id))
    }

    static func remove(_ id: UUID) throws {
        let url = try folder(id)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    static func write(_ index: BodyScanIndex) throws {
        try write(index.encoded(), to: root().appending(path: indexName))
    }

    /// The index, rebuilt from each scan's own file when it's missing or damaged. Throws when files can't be read at
    /// all (the phone is locked), so nothing is written over them.
    static func readIndex() throws -> BodyScanIndex {
        let root = try root()
        let url = root.appending(path: indexName)
        if FileManager.default.fileExists(atPath: url.path) {
            let data = try Data(contentsOf: url)
            if let index = try? BodyScanIndex.decoded(from: data) { return index }
        }
        var scans: [BodyScan] = []
        for item in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        where UUID(uuidString: item.lastPathComponent) != nil {
            let file = item.appending(path: scanName)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            if let scan = try? BodyScanIndex.decoder.decode(BodyScan.self, from: Data(contentsOf: file)) { scans.append(scan) }
        }
        return BodyScanIndex(scans: scans)
    }

    /// One frame, decoded no bigger than it's shown.
    static func image(_ frame: BodyScan.Frame, of scan: UUID, maxPixels: Int) -> CGImage? {
        guard let url = try? folder(scan).appending(path: frame.file),
            let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
    }
}
