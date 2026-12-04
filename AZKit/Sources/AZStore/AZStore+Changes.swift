import AZModel
import Foundation
import GRDB

/// Saving Div's changes, applying them to the plan, and Approve, Decline and Undo (D-008, D-009).
/// The policy (BridgeKit) has already decided each verdict; this only carries it out.
extension AZStore {
    public enum ChangeError: Error, Equatable {
        case notFound
        /// Not waiting for a tap, or past its 7 days for Undo.
        case notAllowed(String)
    }

    /// Saves what one Div job returned. Refused changes are dropped, applied ones change the plan now, proposed
    /// ones wait for Approve. Returns the saved changes.
    @discardableResult
    public func record(
        _ checked: [Checked<Proposal>], job: String, today: String, now: Date = .now, library: Library = .standard
    ) throws -> [DivChange] {
        try writer.write { db in
            var saved: [DivChange] = []
            for item in checked where item.verdict != .refuse {
                var change = DivChange(
                    createdAt: now, job: job, proposal: item.item, status: item.verdict == .apply ? .applied : .proposed,
                    notes: item.notes)
                if item.verdict == .apply {
                    do {
                        // Read again for each change: an earlier one in this list may have added the exercise this one names.
                        let known = try Self.library(library, db)
                        let undo = try Self.apply(&change.proposal.change, changeID: change.id, today: today, db, known)
                        change.undo = try Self.encodeUndo(undo)
                        change.resolvedAt = now
                    } catch ChangeError.notAllowed(let why) {
                        // Couldn't be carried out here (an exercise the library doesn't have): the person decides.
                        change.status = .proposed
                        change.notes.append(why)
                    }
                }
                try change.insert(db)
                saved.append(change)
            }
            return saved
        }
    }

    public func divChange(_ id: UUID) throws -> DivChange? {
        try writer.read { db in try DivChange.fetchOne(db, key: id.uuidString.lowercased()) }
    }

    /// The person tapped Approve.
    public func approve(_ id: UUID, today: String, now: Date = .now, library: Library = .standard) throws {
        try writer.write { db in
            var change = try Self.change(id, db)
            guard change.status == .proposed else { throw ChangeError.notAllowed("It isn't waiting for you.") }
            let known = try Self.library(library, db)
            let undo = try Self.apply(&change.proposal.change, changeID: id, today: today, db, known)
            change.undo = try Self.encodeUndo(undo)
            change.status = .approved
            change.resolvedAt = now
            try change.update(db)
        }
    }

    /// The person said no to a suggestion.
    public func decline(_ id: UUID, now: Date = .now) throws {
        try writer.write { db in
            var change = try Self.change(id, db)
            guard change.status == .proposed else { throw ChangeError.notAllowed("It isn't waiting for you.") }
            change.status = .declined
            change.resolvedAt = now
            try change.update(db)
        }
    }

    /// Puts the plan back the way it was before the change. Within 7 days.
    public func undo(_ id: UUID, now: Date = .now) throws {
        try writer.write { db in
            var change = try Self.change(id, db)
            guard change.canUndo(at: now) else { throw ChangeError.notAllowed("Changes can be undone for 7 days.") }
            if let undo = change.undo {
                let rows = try JSONDecoder().decode([SyncRow].self, from: Data(undo.utf8))
                if case .renameMeal(let mealID, _, _) = change.proposal.change {
                    guard let column = rows.first?.columns?.first(where: { $0.name == "name" }), case .text(let oldName) = column.value
                    else { throw ChangeError.notFound }
                    try db.execute(sql: "UPDATE meal SET name = ? WHERE id = ?", arguments: [oldName, mealID.lowercased()])
                } else {
                    try Self.write(rows, db)
                }
            }
            change.status = .undone
            change.resolvedAt = now
            try change.update(db)
        }
    }

    /// Brings back exercises whose swap has run its weeks ("the original comes back on its own").
    public func endSwaps(today: String) throws {
        try writer.write { db in
            for var row in try PlannedExercise.filter(Column("swap_ends_day") != nil && Column("swap_ends_day") <= today).fetchAll(db) {
                guard let original = row.swappedFromID else { continue }
                row.exerciseID = original
                row.swappedFromID = nil
                row.swapEndsDay = nil
                row.loadKg = nil
                row.hitTopOfRangeSessions = 0
                try row.update(db)
            }
        }
    }

    // MARK: Custom exercises

    /// `library` with the exercises Div added for this person (D-047).
    static func library(_ library: Library, _ db: Database) throws -> Library {
        library.adding(try CustomExercise.order(Column("created_at")).fetchAll(db))
    }

    /// `library` with the exercises Div added for this person, for names on screens and in what Div reads.
    public func withCustomExercises(_ library: Library = .standard) throws -> Library {
        try writer.read { db in try Self.library(library, db) }
    }

    public func customExercises() throws -> [CustomExercise] {
        try writer.read { db in try CustomExercise.order(Column("created_at")).fetchAll(db) }
    }

    // MARK: Applying

    static func change(_ id: UUID, _ db: Database) throws -> DivChange {
        guard let change = try DivChange.fetchOne(db, key: id.uuidString.lowercased()) else { throw ChangeError.notFound }
        return change
    }

    static func encodeUndo(_ rows: [SyncRow]) throws -> String? {
        rows.isEmpty ? nil : String(decoding: try JSONEncoder().encode(rows), as: UTF8.self)
    }

    /// Carries out one change and returns the rows as they were before it, for Undo.
    static func apply(_ change: inout PlanChange, changeID: UUID, today: String, _ db: Database, _ library: Library) throws -> [SyncRow] {
        func exerciseID(_ name: String) -> String { library.exercise(named: name)?.id ?? name.lowercased() }
        func before<R: StoredRecord & Identifiable>(_ records: [R]) throws -> [SyncRow] where R.ID == UUID {
            try records.map { try row(db, table: R.databaseTableName, id: $0.id.uuidString.lowercased()) }
        }

        func sessions(named name: String) throws -> [PlannedSession] {
            let found = try PlannedSession.fetchAll(db).filter { $0.name.lowercased() == name.lowercased() }
            guard !found.isEmpty else { throw ChangeError.notAllowed("\(name) isn't in the plan.") }
            return found
        }

        switch change {
        case .setLoad(let exercise, let newLoadKg):
            let rows = try PlannedExercise.filter(Column("exercise_id") == exerciseID(exercise)).fetchAll(db)
            let undo = try before(rows)
            for var row in rows {
                row.loadKg = newLoadKg
                row.hitTopOfRangeSessions = 0
                try row.update(db)
            }
            return undo

        case .setPrescription(let exercise, let sets, let repMin, let repMax):
            guard (1...10).contains(sets), (1...30).contains(repMin), (1...30).contains(repMax), repMin <= repMax else {
                throw ChangeError.notAllowed("\(sets) x \(repMin)-\(repMax) is outside 1 to 10 sets and 1 to 30 reps.")
            }
            let rows = try PlannedExercise.filter(Column("exercise_id") == exerciseID(exercise)).fetchAll(db)
            guard !rows.isEmpty else { throw ChangeError.notAllowed("\(exercise) isn't in the plan.") }
            let undo = try before(rows)
            for var row in rows {
                row.sets = sets
                row.repMin = repMin
                row.repMax = repMax
                row.hitTopOfRangeSessions = 0
                try row.update(db)
            }
            return undo

        case .setTargetRIR(let exercise, let rir):
            guard (0...4).contains(rir) else { throw ChangeError.notAllowed("\(rir) reps left is outside 0 to 4.") }
            let rows = try PlannedExercise.filter(Column("exercise_id") == exerciseID(exercise)).fetchAll(db)
            guard !rows.isEmpty else { throw ChangeError.notAllowed("\(exercise) isn't in the plan.") }
            let undo = try before(rows)
            for var row in rows {
                row.targetRIR = Double(rir)
                try row.update(db)
            }
            return undo

        case .renameMeal(let mealID, let name, _):
            guard let newName = PlanChange.mealName(name) else {
                throw ChangeError.notAllowed("A meal name is 1 to 60 characters.")
            }
            guard let meal = try Meal.fetchOne(db, key: mealID.lowercased()), !meal.removed else {
                throw ChangeError.notAllowed("That meal isn't in the log.")
            }
            guard PlanChange.mealName(meal.name) != newName else { throw ChangeError.notAllowed("The meal already has that name.") }
            let id = meal.id.uuidString.lowercased()
            let undo = SyncRow(table: "meal", id: id, columns: [SyncColumn("name", .text(meal.name))])
            change = .renameMeal(mealID: id, name: newName, from: meal.name)
            try db.execute(sql: "UPDATE meal SET name = ? WHERE id = ?", arguments: [newName, id])
            return [undo]

        case .addCustomExercise(let name, let muscles, let equipment):
            if library.exercise(named: name) != nil { return [] }  // already there, under this name or a close one
            if let problem = CustomExercise.problem(name: name, muscles: muscles, equipment: equipment) {
                throw ChangeError.notAllowed(problem)
            }
            var seen = Set<String>()
            try CustomExercise(
                id: CustomExercise.slug(name), name: name.trimmingCharacters(in: .whitespaces),
                primaryMuscles: muscles.filter { seen.insert($0).inserted },
                equipment: CustomExercise.normalizedEquipment(equipment) ?? "other"
            ).save(db)
            return []  // nothing to put back: an unused library entry does no harm

        case .swapExercise(let from, let to, let weeks):
            guard let replacement = library.exercise(named: to) else {
                throw ChangeError.notAllowed("\(to) isn't in the exercise library yet.")
            }
            let rows = try PlannedExercise.filter(Column("exercise_id") == exerciseID(from)).fetchAll(db)
            let undo = try before(rows)
            for var row in rows {
                row.swappedFromID = row.swappedFromID ?? row.exerciseID
                row.exerciseID = replacement.id
                row.swapEndsDay = weeks > 0 ? Day.adding(7 * weeks, to: today) : nil
                row.loadKg = nil
                row.hitTopOfRangeSessions = 0
                try row.update(db)
            }
            return undo

        case .addExercise(let session, let exercise, let sets, let repMin, let repMax, let position):
            guard (1...10).contains(sets), (1...30).contains(repMin), (1...30).contains(repMax), repMin <= repMax else {
                throw ChangeError.notAllowed("\(sets) x \(repMin)-\(repMax) is outside 1 to 10 sets and 1 to 30 reps.")
            }
            guard let added = library.exercise(named: exercise) else {
                throw ChangeError.notAllowed("\(exercise) isn't in the exercise library yet.")
            }
            let sessions = try sessions(named: session)
            var undo: [SyncRow] = []
            var plans: [(session: PlannedSession, rows: [PlannedExercise])] = []
            for s in sessions {
                let rows = try PlannedExercise.filter(Column("session_id") == s.id.uuidString.lowercased()).order(Column("position"))
                    .fetchAll(db)
                if rows.contains(where: { $0.exerciseID == added.id }) {
                    throw ChangeError.notAllowed("\(exercise) is already in \(s.name).")
                }
                plans.append((s, rows))
            }
            for (s, rows) in plans {
                let index = min(max((position ?? rows.count + 1) - 1, 0), rows.count)
                let new = PlannedExercise(
                    sessionID: s.id, exerciseID: added.id, position: index, sets: sets, repMin: repMin, repMax: repMax)
                undo.append(try Self.row(db, table: PlannedExercise.databaseTableName, id: new.id.uuidString.lowercased()))
                var next = rows
                next.insert(new, at: index)
                undo += try before(next.enumerated().filter { $0.element.id != new.id && $0.element.position != $0.offset }.map(\.element))
                try new.insert(db)
                for (i, var row) in next.enumerated() where row.id != new.id && row.position != i {
                    row.position = i
                    try row.update(db)
                }
            }
            return undo

        case .removeExercise(let session, let exercise):
            let target = library.exercise(named: exercise)?.id ?? exercise.lowercased()
            var undo: [SyncRow] = []
            for s in try sessions(named: session) {
                let rows = try PlannedExercise.filter(Column("session_id") == s.id.uuidString.lowercased()).order(Column("position"))
                    .fetchAll(db)
                guard let gone = rows.first(where: { $0.exerciseID == target }) ?? rows.first(where: { $0.swappedFromID == target })
                else { throw ChangeError.notAllowed("\(exercise) isn't in \(s.name).") }
                guard rows.count > 1 else { throw ChangeError.notAllowed("\(s.name) needs at least one exercise.") }
                undo += try before(rows)
                try gone.delete(db)
                for (i, var row) in rows.filter({ $0.id != gone.id }).enumerated() where row.position != i {
                    row.position = i
                    try row.update(db)
                }
            }
            return undo

        case .reorderExercises(let session, let order):
            let ids = order.map { exerciseID($0) }
            var undo: [SyncRow] = []
            var plans: [(rows: [PlannedExercise], ids: [String])] = []
            for s in try sessions(named: session) {
                let rows = try PlannedExercise.filter(Column("session_id") == s.id.uuidString.lowercased()).order(Column("position"))
                    .fetchAll(db)
                guard ids.count == rows.count, Set(ids) == Set(rows.map(\.exerciseID)) else {
                    throw ChangeError.notAllowed("The new order has to list each of the \(rows.count) exercises in \(s.name) once.")
                }
                plans.append((rows, ids))
            }
            for (rows, ids) in plans {
                undo += try before(rows)
                for var row in rows {
                    row.position = ids.firstIndex(of: row.exerciseID) ?? row.position
                    try row.update(db)
                }
            }
            return undo

        case .moveSession(let session, let toDay, let thisWeekOnly):
            guard let weekday = PlannedSession.weekdayNames.firstIndex(where: { $0.lowercased() == toDay.lowercased() }) else {
                throw ChangeError.notAllowed("\(toDay) isn't a day of the week.")
            }
            let rows = try PlannedSession.fetchAll(db).filter { $0.name.lowercased() == session.lowercased() }
            let undo = try before(rows)
            for var row in rows {
                if thisWeekOnly {
                    row.movedToWeekday = weekday + 1
                    row.movedUntilDay = Day.adding(7 - (Day.weekday(today) ?? 7), to: today)  // this Sunday
                } else {
                    row.weekday = weekday + 1
                    row.movedToWeekday = nil
                    row.movedUntilDay = nil
                }
                try row.update(db)
            }
            return undo

        case .setCalorieTarget(let kcal):
            return try setTarget(today: today, changeID: changeID, db) { $0.kcal = kcal }

        case .setProteinTarget(let gramsPerKg):
            return try setTarget(today: today, changeID: changeID, db) { $0.proteinGPerKg = gramsPerKg }

        case .changeVolume, .scheduleDeload:
            // TODO: add the sets to the plan, and a deload week, once the plan has per-muscle volume. For now the
            // change is recorded and Div's next review reads it.
            return []
        }
    }

    /// A new target from today, starting from the current one. Today's own target is changed in place.
    static func setTarget(today: String, changeID: UUID, _ db: Database, edit: (inout NutritionTarget) -> Void) throws -> [SyncRow] {
        let current = try NutritionTarget.filter(Column("start_day") <= today).order(Column("start_day").desc).fetchOne(db)
        var target =
            current.map {
                $0.startDay == today
                    ? $0
                    : NutritionTarget(
                        startDay: today, kcal: $0.kcal, proteinGPerKg: $0.proteinGPerKg, source: .div, fatG: $0.fatG, waterMl: $0.waterMl,
                        carbsG: $0.carbsG, macroPercent: $0.macroPercent, microGoals: $0.microGoals)
            }
            ?? NutritionTarget(startDay: today, kcal: 0, proteinGPerKg: 0, source: .div)
        let undo = [try row(db, table: NutritionTarget.databaseTableName, id: target.id.uuidString.lowercased())]
        edit(&target)
        target.source = .div
        target.divChangeID = changeID
        try target.save(db)
        return undo
    }
}
