import Foundation

/// The body scans' folder, set aside for a logout. Scans never reach the Mac, so they're only ever on this phone: the
/// folder moves aside in one rename, a wipe that fails moves it back, and a wipe that works removes it. Nothing here
/// is synced.
nonisolated enum LogOutScans {
    /// Moves the scans folder aside and makes an empty one in its place. Returns where the scans are now.
    static func stage() throws -> URL {
        let manager = FileManager.default
        let root = try ScanFiles.root()
        let staged = root.deletingLastPathComponent().appending(path: "BodyScans-logout-\(UUID().uuidString)", directoryHint: .isDirectory)
        try manager.moveItem(at: root, to: staged)
        do {
            _ = try ScanFiles.root()
        } catch {
            try manager.moveItem(at: staged, to: root)
            throw error
        }
        return staged
    }

    /// Puts the set-aside scans back. Refuses when the folder in their place has anything in it.
    static func restore(_ staged: URL) throws {
        let manager = FileManager.default
        let root = try ScanFiles.root()
        guard try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).isEmpty else {
            throw CocoaError(.fileWriteFileExists)
        }
        try manager.removeItem(at: root)
        try manager.moveItem(at: staged, to: root)
    }

    /// Removes the set-aside scans for good, once the wipe has gone through.
    static func discard(_ staged: URL) throws {
        try FileManager.default.removeItem(at: staged)
    }
}
