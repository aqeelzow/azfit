import AZModel
import AZStore
import AZSync
import Foundation
import Testing

@testable import BridgeKit

/// The Mac's side of logging out: a backup never overwrites a newer copy here, and each person's data stays theirs.
@Suite struct LogOutBridgeTests {
    func person(_ name: String) throws -> Profile {
        Profile(name: name, sex: .female, birthYear: 1994, heightCm: 168, goal: .recomp, trainingDays: 3)
    }

    func food(_ name: String) -> CustomFood {
        CustomFood(name: name, servingLabel: "1 bar", kcal: 200, proteinG: 20, carbsG: 22, fatG: 6)
    }

    @Test func aBackupThatWouldOverwriteAMacEditIsRefusedAndWritesNothing() async throws {
        let phone = try AZStore.inMemory()
        try phone.start(try person("Sam"), weightKg: 60, today: "2026-11-25")
        let id = try #require(try phone.profile()?.id)
        let people = PeopleStores(folder: FileManager.default.temporaryDirectory.appending(path: "azfit-logout-\(UUID().uuidString)"))
        let jobs = PhoneJobs(div: { throw CancellationError() }, people: people)

        let first = try phone.snapshot()
        #expect(await jobs.handle(Request(job: .logoutBackup(first), person: id)) == .backupConfirmed(first.rows.count))

        // Div edits the Mac after that copy. The phone's next backup is stale and must not be written over it.
        try people.store(for: id).setName("Div's edit")
        let stale = try phone.snapshot()
        let outcome = await jobs.handle(Request(job: .logoutBackup(stale), person: id))
        guard case .failed(let reason) = outcome else {
            Issue.record("expected a refused backup, got \(outcome)")
            return
        }
        #expect(reason.contains("changed on your Mac"))
        #expect(try people.store(for: id).profile()?.name == "Div's edit")
    }

    @Test func aFreshPersonOnTheSameMacKeepsEveryAccountSeparate() async throws {
        let people = PeopleStores(folder: FileManager.default.temporaryDirectory.appending(path: "azfit-logout-\(UUID().uuidString)"))
        let jobs = PhoneJobs(div: { throw CancellationError() }, people: people)

        // Sam logs out with a food, backed up to the Mac.
        let sam = try AZStore.inMemory()
        try sam.start(try person("Sam"), weightKg: 60, today: "2026-11-25")
        let samID = try #require(try sam.profile()?.id)
        try sam.saveCustomFood(food("Sam's bar"))
        let samBackup = try sam.snapshot()
        #expect(await jobs.handle(Request(job: .logoutBackup(samBackup), person: samID)) == .backupConfirmed(samBackup.rows.count))

        // Alex starts fresh on the same phone, with their own food, and syncs as their own person.
        let alex = try AZStore.inMemory()
        try alex.start(try person("Alex"), weightKg: 80, today: "2026-11-25")
        let alexID = try #require(try alex.profile()?.id)
        try alex.saveCustomFood(food("Alex's bar"))
        let push = try alex.outgoingChanges(to: "bridge", customFoods: true)
        guard case .synced = await jobs.handle(Request(job: .sync(SyncPush(batch: push, since: 0)), person: alexID)) else {
            Issue.record("Alex's sync didn't go through")
            return
        }

        #expect(try people.store(for: samID).customFoods().map(\.name) == ["Sam's Bar"])
        #expect(try people.store(for: alexID).customFoods().map(\.name) == ["Alex's Bar"])
        #expect(try people.people().count == 2)
    }
}
