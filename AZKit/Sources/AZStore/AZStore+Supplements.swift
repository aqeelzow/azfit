import AZMath
import AZModel
import Foundation
import GRDB

extension AZStore {
    /// Every supplement that hasn't been removed, oldest first.
    public func supplements() throws -> [Supplement] {
        try writer.read { db in
            try Supplement.filter(Column("removed") == false).order(Column("created_at"), Column.rowID).fetchAll(db)
        }
    }

    public func saveSupplement(_ supplement: Supplement) throws {
        try save(supplement)
    }

    /// Hides a supplement from days after this. Days where it was ticked keep showing it. The row stays.
    public func removeSupplement(_ id: UUID) throws {
        try writer.write { db in
            guard var supplement = try Supplement.fetchOne(db, key: id.uuidString.lowercased()) else { return }
            supplement.removed = true
            try supplement.update(db)
        }
    }

    /// The supplements on a day's list and whether each was taken: those whose weekdays include the day's, plus any
    /// removed one that was ticked that day.
    public func supplementsDue(on day: String) throws -> [(supplement: Supplement, taken: Bool)] {
        try writer.read { db in
            let logs = try SupplementLog.filter(Column("day") == day).fetchAll(db)
            let taken = Dictionary(logs.map { ($0.supplementID, $0.taken) }, uniquingKeysWith: { $1 })
            let weekday = Day.weekday(day)
            return try Supplement.order(Column("created_at"), Column.rowID).fetchAll(db).compactMap { supplement in
                let tickedToday = taken[supplement.id] == true
                if supplement.removed { return tickedToday ? (supplement, true) : nil }
                guard tickedToday || weekday.map(supplement.weekdays.contains) == true else { return nil }
                return (supplement, tickedToday)
            }
        }
    }

    /// Sets whether a supplement was taken on a day. Unticking keeps the row with `taken` false.
    public func setTaken(_ supplementID: UUID, day: String, taken: Bool, at: Date = .now) throws {
        try writer.write { db in
            if var log = try SupplementLog.filter(Column("supplement_id") == supplementID.uuidString.lowercased() && Column("day") == day)
                .fetchOne(db)
            {
                guard log.taken != taken else { return }
                log.taken = taken
                log.at = at
                try log.update(db)
            } else {
                try SupplementLog(supplementID: supplementID, day: day, taken: taken, at: at).insert(db)
            }
        }
    }

    /// The supplements taken on a day, each with when it was ticked.
    public func takenSupplements(on day: String) throws -> [TakenSupplement] {
        let due = try supplementsDue(on: day).filter(\.taken).map(\.supplement)
        let logs = try writer.read { db in try SupplementLog.filter(Column("day") == day).fetchAll(db) }
        let times = Dictionary(logs.filter(\.taken).map { ($0.supplementID, $0.at) }, uniquingKeysWith: { $1 })
        return due.map { TakenSupplement(supplement: $0, at: times[$0.id] ?? .now) }
    }

    /// What the supplements taken on a day add to its micronutrient totals, and how many of them counted. Removed
    /// supplements count on the days they were taken. Untaken ones, and ones in units that can't convert, add nothing.
    func supplementMicros(on day: String) throws -> (micros: [String: Double], counted: Int) {
        var micros: [String: Double] = [:]
        var counted = 0
        for supplement in try takenSupplements(on: day).map(\.supplement) {
            guard let micro = supplement.micronutrient,
                let amount = SupplementMath.amount(of: micro, in: supplement.amount, unit: supplement.unit)
            else { continue }
            micros[micro.rawValue, default: 0] += amount
            counted += 1
        }
        return (micros, counted)
    }
}
