import AZModel
import Foundation
import GRDB
import Testing

@testable import AZStore

/// Custom foods sync to a peer that can take them, and only then. The phone is the source; the Mac is a peer that
/// may be older and never receives the foods, so it is never told it has them.
@Suite struct CustomFoodSyncTests {
    static let bridge = "bridge"

    func food(_ name: String) -> CustomFood {
        CustomFood(name: name, servingLabel: "1 bar", kcal: 200, proteinG: 20, carbsG: 22, fatG: 6)
    }

    @Test func foodsThatExistedBeforeTheMigrationAreQueuedOnce() throws {
        // A database that already ran v8 (a no-op for custom foods), with a food in it.
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v8 custom food snapshots")
        let existing = food("Old bar")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO custom_food (id, name, serving_label, kcal, protein_g, carbs_g, fat_g, created_at)
                    VALUES (?, 'Old bar', '1 bar', 200, 20, 22, 6, '2026-11-20T10:00:00Z')
                    """, arguments: [existing.id.uuidString.lowercased()])
        }
        let store = try AZStore(writer: queue)
        #expect(try store.outgoingChanges(to: Self.bridge, customFoods: true).rows.map(\.table) == ["custom_food"])
        // Running the migrations again (every launch) must not queue it a second time.
        _ = try AZStore(writer: queue)
        let queued = try queue.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_log WHERE table_name = 'custom_food'") }
        #expect(queued == 1)
    }

    @Test func newFoodsSyncOnceToACapablePeer() throws {
        let phone = try AZStore.inMemory()
        try phone.start(person(), weightKg: 82, today: "2026-11-25")
        let bar = food("Test bar")
        try phone.saveCustomFood(bar)
        let bridge = try AZStore.inMemory()

        let batch = try phone.outgoingChanges(to: Self.bridge, customFoods: true)
        #expect(batch.rows.contains { $0.table == "custom_food" && $0.id == bar.id.uuidString.lowercased() })
        try bridge.apply(batch, from: "phone")
        try phone.setAcknowledged(batch.lastSeq, by: Self.bridge)
        #expect(try bridge.customFoods().map(\.name) == ["Test bar"])
        #expect(try phone.outgoingChanges(to: Self.bridge, customFoods: true).rows.isEmpty)
        #expect(try phone.logOutStatus(for: Self.bridge).unsent == 0)
    }

    @Test func anOlderBridgeIsNotToldAboutFoodsItCannotTake() throws {
        let phone = try AZStore.inMemory()
        try phone.start(person(), weightKg: 82, today: "2026-11-25")
        try phone.saveCustomFood(food("Test bar"))
        let oldBridge = try AZStore.inMemory()

        // The bridge doesn't take custom foods: the batch leaves them out, and the sequence still moves on, so the
        // exchange ends instead of looping on them.
        let batch = try phone.outgoingChanges(to: Self.bridge, customFoods: false)
        #expect(batch.rows.allSatisfy { $0.table != "custom_food" })
        #expect(batch.more == false)
        try oldBridge.apply(batch, from: "phone")
        try phone.setAcknowledged(batch.lastSeq, by: Self.bridge)
        #expect(try oldBridge.customFoods().isEmpty)

        // The food is still owed: it isn't counted as delivered, so a backup or a wipe can't treat it as safe.
        let status = try phone.logOutStatus(for: Self.bridge)
        #expect(status.acknowledgedSeq == status.newestSeq)
        #expect(status.unsent == 1)

        // Once that bridge can take foods, the owed food is sent again.
        let later = try phone.outgoingChanges(to: Self.bridge, customFoods: true)
        #expect(later.rows.map(\.table) == ["custom_food"])
        try oldBridge.apply(later, from: "phone")
        try phone.setAcknowledged(later.lastSeq, by: Self.bridge)
        #expect(try oldBridge.customFoods().map(\.name) == ["Test bar"])
        #expect(try phone.logOutStatus(for: Self.bridge).unsent == 0)
    }

    @Test func anOlderPhoneGetsNoFoodsFromANewBridge() throws {
        let bridge = try AZStore.inMemory()
        try bridge.start(person(), weightKg: 82, today: "2026-11-25")
        try bridge.saveCustomFood(food("Bridge copy"))
        // An older phone asks without custom foods: it gets the account rows only, and the exchange completes.
        let pull = try bridge.changes(after: 0)
        #expect(pull.rows.allSatisfy { $0.table != "custom_food" })
        #expect(pull.more == false)
    }

    @Test func aWipeRefusesStaleOrUnsavedStateUnlessDiscarded() throws {
        let phone = try AZStore.inMemory()
        try phone.start(person(), weightKg: 82, today: "2026-11-25")
        try phone.saveCustomFood(food("Test bar"))
        let newest = try phone.lastSeq()

        #expect(throws: LogOutProblem.changedSinceBackup) {
            try phone.wipeAccountData(WipeCheck(newestSeq: newest - 1, discardingUnsaved: true, peer: Self.bridge))
        }
        let unsent = try phone.logOutStatus(for: Self.bridge).unsent
        #expect(unsent > 0)
        #expect(throws: LogOutProblem.unsaved(unsent)) {
            try phone.wipeAccountData(WipeCheck(newestSeq: newest, discardingUnsaved: false, peer: Self.bridge))
        }
        #expect(try phone.profile() != nil)
        #expect(try phone.customFoods().count == 1)

        try phone.wipeAccountData(WipeCheck(newestSeq: newest, discardingUnsaved: true, peer: Self.bridge))
        #expect(try phone.profile() == nil)
        #expect(try phone.customFoods().isEmpty)
    }

    @Test func aBackupNeverOverwritesAChangeMadeOnTheMac() throws {
        let phone = try AZStore.inMemory()
        try phone.start(person(), weightKg: 82, today: "2026-11-25")
        let bridge = try AZStore.inMemory()
        try bridge.apply(try phone.snapshot(), from: "phone")

        // Div edits the Mac after the phone's copy was taken.
        try bridge.setName("Div's edit")
        let backup = try phone.snapshot()
        #expect(throws: BackupConflict(changedRows: 1)) { try bridge.applyBackup(backup, from: "phone") }
        #expect(try bridge.profile()?.name == "Div's edit")

        // After the phone syncs that edit, the backup goes through.
        try phone.apply(try bridge.changes(after: 0), from: "bridge")
        let fresh = try phone.snapshot()
        #expect(try bridge.applyBackup(fresh, from: "phone") == fresh.rows.count)
    }

    @Test func aBackupSurvivesTheJSONRoundTripWithoutFakeConflicts() throws {
        let phone = try AZStore.inMemory()
        try phone.start(person(), weightKg: 82, today: "2026-11-25")
        try phone.saveCustomFood(food("Test bar"))
        let bridge = try AZStore.inMemory()
        _ = try bridge.applyBackup(try phone.snapshot(), from: "phone")
        // Whole-number reals travel as integers on the wire; that's the same value, not a change.
        let wire = try JSONDecoder().decode(SyncBatch.self, from: JSONEncoder().encode(try phone.snapshot()))
        #expect(try bridge.applyBackup(wire, from: "phone") == wire.rows.count)
    }

    @Test func aRestoredPersonKeepsFoodsAndNewWritesSync() throws {
        let phone = try AZStore.inMemory()
        try phone.start(person(), weightKg: 82, today: "2026-11-25")
        try phone.saveCustomFood(food("Test bar"))
        let bridge = try AZStore.inMemory()
        let backup = try phone.snapshot()
        _ = try bridge.applyBackup(backup, from: "phone")
        try phone.confirmBackup(through: backup.lastSeq, by: Self.bridge)
        try phone.wipeAccountData(WipeCheck(newestSeq: backup.lastSeq, discardingUnsaved: false, peer: Self.bridge))

        // Signing in on a fresh phone restores the foods, then new writes go to the Mac numbered after its copy.
        let next = try AZStore.inMemory()
        try next.restore(try bridge.snapshot(), phoneSeqOnBridge: try bridge.receivedSeq(from: "phone"), from: Self.bridge)
        #expect(try next.customFoods().map(\.name) == ["Test bar"])
        try next.saveCustomFood(food("New bar"))
        let push = try next.outgoingChanges(to: Self.bridge, customFoods: true)
        #expect(Set(push.rows.map(\.table)) == ["custom_food"])
        try bridge.apply(push, from: "phone")
        #expect(try bridge.customFoods().map(\.name).sorted() == ["New bar", "Test bar"])
    }
}
