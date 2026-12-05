import Foundation
import GRDB

/// A row as it travels between the phone and the bridge: its table, its ID, and its columns (nil when deleted).
public struct SyncRow: Codable, Sendable, Equatable {
    public var table: String
    public var id: String
    /// A list, not a dictionary, so JSON key conversion never touches column names.
    public var columns: [SyncColumn]?

    public init(table: String, id: String, columns: [SyncColumn]?) {
        self.table = table
        self.id = id
        self.columns = columns
    }
}

public struct SyncColumn: Codable, Sendable, Equatable {
    public var name: String
    public var value: SyncValue

    public init(_ name: String, _ value: SyncValue) {
        self.name = name
        self.value = value
    }
}

/// The rows written since `after`, and the sequence to ask from next time.
public struct SyncBatch: Codable, Sendable, Equatable {
    public var rows: [SyncRow]
    public var lastSeq: Int64
    /// More rows are waiting after `lastSeq`.
    public var more: Bool

    public init(rows: [SyncRow], lastSeq: Int64, more: Bool) {
        self.rows = rows
        self.lastSeq = lastSeq
        self.more = more
    }
}

/// A column value. Every column here is null, a number or text.
public enum SyncValue: Codable, Sendable, Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let int = try? c.decode(Int64.self) {
            self = .integer(int)
        } else if let double = try? c.decode(Double.self) {
            self = .real(double)
        } else {
            self = .text(try c.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .integer(let value): try c.encode(value)
        case .real(let value): try c.encode(value)
        case .text(let value): try c.encode(value)
        }
    }

    init(_ value: DatabaseValue) {
        switch value.storage {
        case .null, .blob: self = .null
        case .int64(let int): self = .integer(int)
        case .double(let double): self = .real(double)
        case .string(let string): self = .text(string)
        }
    }

    var databaseValue: DatabaseValue {
        switch self {
        case .null: .null
        case .integer(let value): value.databaseValue
        case .real(let value): value.databaseValue
        case .text(let value): value.databaseValue
        }
    }
}

extension AZStore {
    public enum SyncError: Error, Equatable {
        case unknownTable(String)
        case unknownColumn(table: String, column: String)
    }

    /// The latest sequence written here.
    public func lastSeq() throws -> Int64 {
        try writer.read { db in try Int64.fetchOne(db, sql: "SELECT MAX(seq) FROM sync_log") ?? 0 }
    }

    /// Rows written here after `seq`, each once in its latest state, oldest first. Custom foods are only included
    /// when the peer can take them; a skipped one still moves `lastSeq` on, so the peer never stalls on it.
    public func changes(after seq: Int64, customFoods: Bool = false, limit: Int = 500) throws -> SyncBatch {
        try writer.read { db in
            let entries = try Row.fetchAll(
                db,
                sql: """
                    SELECT seq, table_name, row_id, deleted FROM sync_log
                    WHERE seq IN (SELECT MAX(seq) FROM sync_log WHERE seq > ? GROUP BY table_name, row_id)
                    ORDER BY seq LIMIT ?
                    """, arguments: [seq, limit + 1])
            var rows: [SyncRow] = []
            var last = seq
            for entry in entries.prefix(limit) {
                let table: String = entry["table_name"]
                let id: String = entry["row_id"]
                last = entry["seq"]
                guard Schema.tables.contains(table) || (customFoods && table == Self.customFoodTable) else { continue }
                let deleted: Bool = entry["deleted"]
                rows.append(deleted ? SyncRow(table: table, id: id, columns: nil) : try Self.row(db, table: table, id: id))
            }
            return SyncBatch(rows: rows, lastSeq: last, more: entries.count > limit)
        }
    }

    /// Writes rows from `peer` without logging them for sync, and remembers how far that peer got.
    public func apply(_ batch: SyncBatch, from peer: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE sync_state SET applying = 1")
            try Self.write(batch.rows, db)
            try db.execute(sql: "UPDATE sync_state SET applying = 0")
            try db.execute(
                sql: """
                    INSERT INTO sync_peer (peer_id, received_seq, acknowledged_seq) VALUES (?, ?, 0)
                    ON CONFLICT(peer_id) DO UPDATE SET received_seq = MAX(received_seq, excluded.received_seq)
                    """, arguments: [peer, batch.lastSeq])
        }
    }

    /// A row as it is now, or as deleted when it doesn't exist.
    static func row(_ db: Database, table: String, id: String) throws -> SyncRow {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM \(table) WHERE id = ?", arguments: [id]) else {
            return SyncRow(table: table, id: id, columns: nil)
        }
        // An unset reps-left target and a food with a time (the default) aren't sent, so a peer on a build from before
        // those columns keeps working until one is set.
        let names = row.columnNames.filter {
            !(table == "planned_exercise" && $0 == "target_rir" && row[$0] as DatabaseValue == .null)
                && !(table == "meal" && $0 == "has_time" && row[$0] as DatabaseValue == 1.databaseValue)
                && !(table == "meal" && $0 == "brand" && row[$0] as DatabaseValue == .null)
                && !(table == "supplement" && $0 == "remind_minute" && row[$0] as DatabaseValue == .null)
                && !(table == "custom_food" && $0 == "micros" && row[$0] as DatabaseValue == .null)
        }
        return SyncRow(table: table, id: id, columns: names.map { SyncColumn($0, SyncValue(row[$0] as DatabaseValue)) })
    }

    /// Upserts or deletes rows. Only known tables and columns.
    static func write(_ rows: [SyncRow], _ db: Database) throws {
        for row in rows {
            guard Schema.snapshotTables.contains(row.table) else { throw SyncError.unknownTable(row.table) }
            guard let columns = row.columns else {
                try db.execute(sql: "DELETE FROM \(row.table) WHERE id = ?", arguments: [row.id])
                continue
            }
            let known = Set(try db.columns(in: row.table).map(\.name))
            if let unknown = columns.first(where: { !known.contains($0.name) }) {
                throw SyncError.unknownColumn(table: row.table, column: unknown.name)
            }
            var all: [SyncColumn] = columns
            // A row without the target is a row with none (an Undo to before one was set sends it that way).
            if row.table == "planned_exercise", known.contains("target_rir"), !all.contains(where: { $0.name == "target_rir" }) {
                all.append(SyncColumn("target_rir", .null))
            }
            // Likewise a meal without it has a time (a row from before the column, or an Undo back to a timed food).
            if row.table == "meal", known.contains("has_time"), !all.contains(where: { $0.name == "has_time" }) {
                all.append(SyncColumn("has_time", .integer(1)))
            }
            // A meal without a brand has none.
            if row.table == "meal", known.contains("brand"), !all.contains(where: { $0.name == "brand" }) {
                all.append(SyncColumn("brand", .null))
            }
            // A supplement without a reminder time has none.
            if row.table == "supplement", known.contains("remind_minute"), !all.contains(where: { $0.name == "remind_minute" }) {
                all.append(SyncColumn("remind_minute", .null))
            }
            // And a custom food without micros has none.
            if row.table == "custom_food", known.contains("micros"), !all.contains(where: { $0.name == "micros" }) {
                all.append(SyncColumn("micros", .null))
            }
            let names = all.map { $0.name }
            let marks = Array(repeating: "?", count: names.count).joined(separator: ", ")
            let updates = names.filter { $0 != "id" }.map { "\($0) = excluded.\($0)" }.joined(separator: ", ")
            try db.execute(
                sql:
                    "INSERT INTO \(row.table) (\(names.joined(separator: ", "))) VALUES (\(marks)) ON CONFLICT(id) DO UPDATE SET \(updates)",
                arguments: StatementArguments(all.map { $0.value.databaseValue }))
        }
    }

    /// The last sequence of ours that `peer` confirmed it has: send it rows after this.
    public func acknowledgedSeq(by peer: String) throws -> Int64 {
        try writer.read { db in
            try Int64.fetchOne(db, sql: "SELECT acknowledged_seq FROM sync_peer WHERE peer_id = ?", arguments: [peer]) ?? 0
        }
    }

    public func setAcknowledged(_ seq: Int64, by peer: String) throws {
        try writer.write { db in
            try db.execute(
                sql: """
                    INSERT INTO sync_peer (peer_id, received_seq, acknowledged_seq) VALUES (?, 0, ?)
                    ON CONFLICT(peer_id) DO UPDATE SET acknowledged_seq = MAX(acknowledged_seq, excluded.acknowledged_seq)
                    """, arguments: [peer, seq])
        }
    }

    /// The last sequence received from `peer`: ask it for changes after this.
    public func receivedSeq(from peer: String) throws -> Int64 {
        try writer.read { db in
            try Int64.fetchOne(db, sql: "SELECT received_seq FROM sync_peer WHERE peer_id = ?", arguments: [peer]) ?? 0
        }
    }

    static let customFoodTable = "custom_food"

    /// What to send `peer` now. A peer that can't take custom foods is marked as owed them (and the foods are queued
    /// again once it can), so skipping them never counts as the peer having them.
    public func outgoingChanges(to peer: String, customFoods: Bool, limit: Int = 500) throws -> SyncBatch {
        try writer.write { db in
            if customFoods {
                if try Self.isOwed(db, peer) {
                    try db.execute(sql: "INSERT INTO sync_log (table_name, row_id, deleted) SELECT 'custom_food', id, 0 FROM custom_food")
                    try db.execute(sql: "UPDATE sync_peer SET custom_foods_pending = 0 WHERE peer_id = ?", arguments: [peer])
                }
            } else {
                try db.execute(
                    sql: """
                        INSERT INTO sync_peer (peer_id, received_seq, acknowledged_seq, custom_foods_pending)
                        SELECT ?, 0, 0, 1 WHERE EXISTS (SELECT 1 FROM custom_food)
                        ON CONFLICT(peer_id) DO UPDATE SET custom_foods_pending = 1
                        """, arguments: [peer])
            }
        }
        return try changes(after: acknowledgedSeq(by: peer), customFoods: customFoods, limit: limit)
    }

    /// Records that `peer` holds everything through `seq` from a complete backup, custom foods included.
    public func confirmBackup(through seq: Int64, by peer: String) throws {
        try writer.write { db in
            try db.execute(
                sql: """
                    INSERT INTO sync_peer (peer_id, received_seq, acknowledged_seq, custom_foods_pending) VALUES (?, 0, ?, 0)
                    ON CONFLICT(peer_id) DO UPDATE SET
                        acknowledged_seq = MAX(acknowledged_seq, excluded.acknowledged_seq), custom_foods_pending = 0
                    """, arguments: [peer, seq])
        }
    }

    /// Where this database stands with `peer`: the newest sequence, what the peer confirmed, and what hasn't reached it.
    public func logOutStatus(for peer: String) throws -> LogOutStatus {
        try writer.read { db in try Self.logOutStatus(db, peer) }
    }

    static func logOutStatus(_ db: Database, _ peer: String) throws -> LogOutStatus {
        let newest = try Int64.fetchOne(db, sql: "SELECT MAX(seq) FROM sync_log") ?? 0
        let acked = try Int64.fetchOne(db, sql: "SELECT acknowledged_seq FROM sync_peer WHERE peer_id = ?", arguments: [peer]) ?? 0
        let foods = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM custom_food") ?? 0
        // Rows changed since the peer's confirmed sequence, once each, plus owed foods the peer was skipped over.
        var unsent =
            try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM (SELECT DISTINCT table_name, row_id FROM sync_log WHERE seq > ?)", arguments: [acked]) ?? 0
        if try isOwed(db, peer) { unsent += foods }
        return LogOutStatus(newestSeq: newest, acknowledgedSeq: acked, unsent: unsent, customFoods: foods)
    }

    static func isOwed(_ db: Database, _ peer: String) throws -> Bool {
        try Int.fetchOne(db, sql: "SELECT custom_foods_pending FROM sync_peer WHERE peer_id = ?", arguments: [peer]) == 1
    }

    /// Stores a phone's complete backup, unless a row here has changed since the phone last synced (Div's edit, say):
    /// then nothing is written, so the backup never overwrites a newer copy. Returns how many rows were stored.
    public func applyBackup(_ snapshot: SyncBatch, from peer: String) throws -> Int {
        try writer.write { db in
            let changed = try snapshot.rows.filter { try Self.differsFromStored($0, db) }.count
            guard changed == 0 else { throw BackupConflict(changedRows: changed) }
            try db.execute(sql: "UPDATE sync_state SET applying = 1")
            try Self.write(snapshot.rows, db)
            try db.execute(sql: "UPDATE sync_state SET applying = 0")
            try db.execute(
                sql: """
                    INSERT INTO sync_peer (peer_id, received_seq, acknowledged_seq) VALUES (?, ?, 0)
                    ON CONFLICT(peer_id) DO UPDATE SET received_seq = MAX(received_seq, excluded.received_seq)
                    """, arguments: [peer, snapshot.lastSeq])
            return snapshot.rows.count
        }
    }

    private static func differsFromStored(_ row: SyncRow, _ db: Database) throws -> Bool {
        guard let columns = row.columns, Schema.snapshotTables.contains(row.table) else { return false }
        guard let stored = try Row.fetchOne(db, sql: "SELECT * FROM \(row.table) WHERE id = ?", arguments: [row.id]) else { return false }
        return columns.contains { column in
            guard stored.hasColumn(column.name) else { return false }
            return !SyncValue(stored[column.name] as DatabaseValue).sameValue(as: column.value)
        }
    }
}

/// A backup refused because rows here changed since the phone's last sync. Nothing was written.
public struct BackupConflict: Error, Equatable, CustomStringConvertible {
    public var changedRows: Int

    public var description: String {
        "\(changedRows) record\(changedRows == 1 ? "" : "s") changed on your Mac since your last sync."
    }
}

/// What still has to reach the Mac before this phone's data can be cleared.
public struct LogOutStatus: Equatable, Sendable {
    /// The newest sequence written here.
    public var newestSeq: Int64
    /// The newest sequence the Mac has confirmed.
    public var acknowledgedSeq: Int64
    /// Rows changed here that the Mac hasn't confirmed, plus custom foods it was skipped over.
    public var unsent: Int
    /// Custom foods on this phone.
    public var customFoods: Int
}

extension SyncValue {
    /// Equal by value, so an integer and the same number stored as a real compare equal (JSON drops the `.0`).
    func sameValue(as other: SyncValue) -> Bool {
        switch (self, other) {
        case (.null, .null): true
        case (.text(let a), .text(let b)): a == b
        case (.integer(let a), .integer(let b)): a == b
        case (.real(let a), .real(let b)): a == b
        case (.integer(let a), .real(let b)), (.real(let b), .integer(let a)): Double(a) == b
        default: false
        }
    }
}
