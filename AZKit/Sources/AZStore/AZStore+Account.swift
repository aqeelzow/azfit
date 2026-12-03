import AZModel
import Foundation
import GRDB

/// A training plan written out: sessions on weekdays, each with its exercises. Used to load a person's own split.
public struct PlanSpec: Codable, Sendable, Equatable {
    public var sessions: [Session]

    public struct Session: Codable, Sendable, Equatable {
        public var name: String
        /// 1 is Monday, 7 is Sunday.
        public var weekday: Int
        public var exercises: [Exercise]

        public init(name: String, weekday: Int, exercises: [Exercise]) {
            self.name = name
            self.weekday = weekday
            self.exercises = exercises
        }
    }

    public struct Exercise: Codable, Sendable, Equatable {
        /// A `Library` ID.
        public var exercise: String
        public var sets: Int
        public var repMin: Int
        public var repMax: Int
        public var loadKg: Double?

        public init(exercise: String, sets: Int, repMin: Int, repMax: Int, loadKg: Double? = nil) {
            self.exercise = exercise
            self.sets = sets
            self.repMin = repMin
            self.repMax = repMax
            self.loadKg = loadKg
        }
    }

    public init(sessions: [Session]) {
        self.sessions = sessions
    }
}

public struct PlanProblem: Error, Equatable, CustomStringConvertible {
    public var description: String
}

/// What the wipe must find still true: the newest sequence the backup covered, and whether the person chose to lose
/// anything the Mac doesn't have yet.
public struct WipeCheck: Equatable, Sendable {
    public var newestSeq: Int64
    public var discardingUnsaved: Bool
    public var peer: String

    public init(newestSeq: Int64, discardingUnsaved: Bool, peer: String) {
        self.newestSeq = newestSeq
        self.discardingUnsaved = discardingUnsaved
        self.peer = peer
    }
}

public enum LogOutProblem: Error, Equatable, CustomStringConvertible {
    /// Something was written after the backup, so the backup is stale. Back up again.
    case changedSinceBackup
    /// This many changes haven't reached the Mac, and the person didn't choose to discard them.
    case unsaved(Int)

    public var description: String {
        switch self {
        case .changedSinceBackup: "Something changed since your backup. Back up again before logging out."
        case .unsaved(let count): "\(count) change\(count == 1 ? "" : "s") haven't reached your Mac yet."
        }
    }
}

extension AZStore {

    // MARK: Plan

    /// Replaces the whole plan with `spec`, and sets the training days to match. Workouts already logged stay.
    public func replacePlan(_ spec: PlanSpec, library: Library = .standard) throws {
        let weekdays = spec.sessions.map(\.weekday)
        guard Set(weekdays).count == weekdays.count, weekdays.allSatisfy({ (1...7).contains($0) }) else {
            throw PlanProblem(description: "Each session needs its own weekday, 1 (Monday) to 7 (Sunday).")
        }
        for exercise in spec.sessions.flatMap(\.exercises) {
            guard library.exercise(exercise.exercise) != nil else {
                throw PlanProblem(description: "\(exercise.exercise) isn't in the exercise library.")
            }
            guard exercise.sets > 0, exercise.repMin > 0, exercise.repMax >= exercise.repMin else {
                throw PlanProblem(description: "\(exercise.exercise) needs sets and a rep range.")
            }
        }
        try writer.write { db in
            _ = try PlannedExercise.deleteAll(db)
            _ = try PlannedSession.deleteAll(db)
            for (position, s) in spec.sessions.sorted(by: { $0.weekday < $1.weekday }).enumerated() {
                let session = PlannedSession(name: s.name, weekday: s.weekday, position: position)
                try session.insert(db)
                for (i, e) in s.exercises.enumerated() {
                    try PlannedExercise(
                        sessionID: session.id, exerciseID: e.exercise, position: i, sets: e.sets, repMin: e.repMin, repMax: e.repMax,
                        loadKg: e.loadKg
                    )
                    .insert(db)
                }
            }
            if var profile = try Profile.fetchOne(db) {
                profile.trainingDays = spec.sessions.count
                try profile.update(db)
            }
        }
    }

    public func setName(_ name: String) throws {
        try writer.write { db in
            guard var profile = try Profile.fetchOne(db) else { return }
            profile.name = name
            try profile.update(db)
        }
    }

    // MARK: Restoring on a new phone

    /// Every row this database holds, for a phone signing in to restore the person from the bridge.
    public func snapshot() throws -> SyncBatch {
        try writer.read { db in
            var rows: [SyncRow] = []
            for table in Schema.snapshotTables {
                for row in try Row.fetchAll(db, sql: "SELECT * FROM \(table)") {
                    let id: String = row["id"]
                    rows.append(
                        SyncRow(table: table, id: id, columns: row.columnNames.map { SyncColumn($0, SyncValue(row[$0] as DatabaseValue)) }))
                }
            }
            let last = try Int64.fetchOne(db, sql: "SELECT MAX(seq) FROM sync_log") ?? 0
            return SyncBatch(rows: rows, lastSeq: last, more: false)
        }
    }

    /// Replaces local custom foods with those in the selected account's complete snapshot.
    public func importCustomFoods(_ snapshot: SyncBatch) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE sync_state SET applying = 1")
            try db.execute(sql: "DELETE FROM custom_food")
            let foods = snapshot.rows.filter { $0.table == "custom_food" && $0.columns != nil }
            for row in foods {
                try Self.write([row], db)
            }
            try db.execute(sql: "UPDATE sync_state SET applying = 0")
        }
    }

    /// Clears all person-specific rows. Checked and cleared in one transaction: if anything was written after the backup
    /// this check was taken for, or something hasn't reached `check.peer` and the person didn't choose to discard it,
    /// nothing is cleared. Nothing is logged for sync, so the peer never sees a deletion.
    public func wipeAccountData(_ check: WipeCheck) throws {
        try writer.write { db in
            let status = try Self.logOutStatus(db, check.peer)
            guard status.newestSeq == check.newestSeq else { throw LogOutProblem.changedSinceBackup }
            if status.unsent > 0, !check.discardingUnsaved { throw LogOutProblem.unsaved(status.unsent) }
            try db.execute(sql: "UPDATE sync_state SET applying = 1")
            for table in Schema.snapshotTables { try db.execute(sql: "DELETE FROM \(table)") }
            try db.execute(sql: "UPDATE sync_peer SET received_seq = 0, acknowledged_seq = 0, custom_foods_pending = 0")
            try db.execute(sql: "DELETE FROM sync_log")
            try db.execute(sql: "UPDATE sqlite_sequence SET seq = 0 WHERE name = 'sync_log'")
            try db.execute(sql: "UPDATE sync_state SET applying = 0")
        }
    }

    /// Restores a person on this (empty) phone from the bridge's snapshot. `phoneSeqOnBridge` is how far the bridge
    /// already got with a phone's writes: this phone numbers its own writes after it, so the bridge doesn't skip them.
    public func restore(_ snapshot: SyncBatch, phoneSeqOnBridge: Int64, from peer: String) throws {
        let accountRows = SyncBatch(
            rows: snapshot.rows.filter { $0.table != "custom_food" }, lastSeq: snapshot.lastSeq, more: snapshot.more)
        try apply(accountRows, from: peer)
        try importCustomFoods(snapshot)
        try writer.write { db in
            try db.execute(
                sql: """
                    INSERT INTO sqlite_sequence (name, seq) SELECT 'sync_log', 0
                    WHERE NOT EXISTS (SELECT 1 FROM sqlite_sequence WHERE name = 'sync_log')
                    """)
            try db.execute(sql: "UPDATE sqlite_sequence SET seq = MAX(seq, ?) WHERE name = 'sync_log'", arguments: [phoneSeqOnBridge])
        }
        try setAcknowledged(phoneSeqOnBridge, by: peer)
    }

    /// The latest day anything was logged, for telling people apart when signing in.
    public func lastActiveDay() throws -> String? {
        try writer.read { db in
            try String.fetchOne(
                db,
                sql: """
                    SELECT MAX(day) FROM (SELECT day FROM meal UNION ALL SELECT day FROM workout UNION ALL SELECT day FROM weigh_in)
                    """)
        }
    }
}
