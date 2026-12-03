import Foundation

/// What the Home Screen, Lock Screen and Control Center widgets show. The app writes it into the App Group container
/// (`WidgetSync`) whenever something changes, and the widgets read it. Shared by both targets.
nonisolated struct WidgetSnapshot: Codable, Equatable, Sendable {
    /// When it was written. A snapshot from an earlier day is out of date.
    var date: Date
    var caloriesTarget: Int?
    var caloriesEaten: Int
    var proteinTarget: Int?
    var proteinEaten: Int
    /// Today's session, or nil on a rest day. Still set once it's done.
    var sessionName: String?
    var workoutDone: Bool
    var nextSessionName: String?
    var nextSessionDate: Date?
    /// The latest weight as the person reads it, "176.4 lb".
    var weightText: String?

    static let groupID = "group.com.azfit.app"

    private static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?.appending(path: "widget-snapshot.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func save() {
        guard let url = Self.fileURL, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Links the widgets open. The app handles them in `onOpenURL`.
nonisolated enum WidgetLink {
    static let eat = URL(string: "azfit://eat")!
    static let train = URL(string: "azfit://train")!
    static let quickAdd = URL(string: "azfit://quickadd")!

    static func isWidgetLink(_ url: URL) -> Bool {
        url.scheme == "azfit" && [eat, train, quickAdd].contains { $0.host() == url.host() }
    }
}
