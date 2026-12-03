import AZModel
import AZStore
import AZSync
import Foundation
import Synchronization
import Testing

@testable import BridgeKit

func tempStore() -> PairingStore {
    PairingStore(url: FileManager.default.temporaryDirectory.appending(path: "azfit-test-\(UUID().uuidString)/pairings.json"))
}

@Suite struct PairingStoreTests {
    @Test func keepsTheBridgeIDAndPairingsAcrossLaunches() throws {
        let store = tempStore()
        let code = store.newCode(bridgeName: "Mac", hosts: [], port: 1)
        store.seen(code.pairingID, phoneName: "iPhone")
        let again = PairingStore(url: store.url)
        #expect(again.bridgeID == store.bridgeID)
        #expect(again.pairings.map(\.phoneName) == ["iPhone"])
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func unscannedCodesExpireAndAreReplaced() {
        let store = tempStore()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = store.newCode(bridgeName: "Mac", hosts: [], port: 1, now: start)
        #expect(store.keys(now: start).count == 1)
        #expect(store.keys(now: start + PairingStore.codeLifetime + 1).isEmpty)
        let second = store.newCode(bridgeName: "Mac", hosts: [], port: 1, now: start)
        #expect(store.pairings.map(\.id) == [second.pairingID])
        #expect(first.pairingID != second.pairingID)
        store.seen(second.pairingID, phoneName: "iPhone")
        #expect(store.keys(now: start + 365 * 86_400).count == 1)
        store.forget(second.pairingID)
        #expect(store.pairings.isEmpty)
    }

    @Test func runSummaryHasTimeTurnsAndPrice() {
        #expect(
            RunInfo(model: "claude-opus-5-5", durationMs: 24_310, turns: 6, costUsdEquivalent: 0.2141).summary
                == "claude-opus-5-5, 24.3 s, 6 turns, about $0.214 at API prices")
        #expect(RunInfo(model: "claude-haiku-5-5", durationMs: 900).summary == "claude-haiku-5-5, 0.9 s")
    }

    @Test func readsClaudeAuthStatus() {
        #expect(ClaudeCLI.parseAuthStatus(stdout: Data(#"{"loggedIn": true, "authMethod": "claude.ai"}"#.utf8), status: 0) == .ready)
        #expect(ClaudeCLI.parseAuthStatus(stdout: Data(#"{"loggedIn": false}"#.utf8), status: 1) == .signedOut)
        #expect(ClaudeCLI.parseAuthStatus(stdout: Data("Not logged in".utf8), status: 1) == .signedOut)
    }
}

/// A real bridge server and a phone link over the network, found through Bonjour.
@Suite(.serialized) struct BridgeServerTests {
    @Test func aPairedPhoneFindsTheBridgeAndAsksDiv() async throws {
        let store = tempStore()
        let server = BridgeServer(
            store: store, bridgeName: "Test bridge \(UUID().uuidString.prefix(6))",
            status: { AccountStatus(account: .chatGPT, claude: .ready) },
            handle: { request in
                guard case .chat(let request) = request.job else { return .failed("no") }
                return .chat(ChatReply(reply: "You said: \(request.message)", model: "claude-test"))
            })
        let code = store.newCode(bridgeName: server.bridgeName, hosts: [], port: 0)
        server.start()
        defer { server.stop() }

        let link = BridgeLink(code: code, phoneName: "Test iPhone")
        let status = try await link.connect(searchFor: .seconds(10))
        #expect(status.claude == .ready)
        #expect(store.pairings.first?.phoneName == "Test iPhone")

        let outcome = try await link.ask(.chat(ChatRequest(message: "hi")))
        #expect(outcome == .chat(ChatReply(reply: "You said: hi", model: "claude-test")))
        link.close()
    }

    @Test @MainActor func aQuestionSurvivesThePhoneLeavingAndIsAnsweredOnce() async throws {
        let store = tempStore()
        let runs = Mutex(0)
        let server = BridgeServer(
            store: store, bridgeName: "Test bridge \(UUID().uuidString.prefix(6))",
            status: { AccountStatus(account: .chatGPT, claude: .ready) },
            handle: { request in
                runs.withLock { $0 += 1 }
                try? await Task.sleep(for: .seconds(1))
                return .chat(ChatReply(reply: "Still here.", model: "test"))
            })
        let code = store.newCode(bridgeName: server.bridgeName, hosts: [], port: 0)
        server.start()
        defer { server.stop() }
        let phone = BridgeConnection(storage: MemoryPairingStorage(), phoneName: "iPhone", retryDelays: [.milliseconds(100)])
        try phone.pair(text: code.text)
        defer { phone.stop() }
        for _ in 0..<100 where !phone.isReady { try await Task.sleep(for: .milliseconds(100)) }
        #expect(phone.isReady)

        let answer = Task { try await phone.ask(.chat(ChatRequest(message: "hi"))) }
        for _ in 0..<50 where runs.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(phone.isAnswering)
        // Leaving the app closes the connection while Div is still working; coming back reconnects.
        phone.stop()
        try await Task.sleep(for: .milliseconds(300))
        phone.connect()
        #expect(try await answer.value == .chat(ChatReply(reply: "Still here.", model: "test")))
        #expect(runs.withLock { $0 } == 1)
        #expect(!phone.isAnswering)
    }

    @Test func theAddressInTheCodeWorksWithoutBonjour() async throws {
        let store = tempStore()
        let server = BridgeServer(
            store: store, bridgeName: "Test bridge", status: { AccountStatus(account: .claude, claude: .signedOut) },
            handle: { _ in .failed("x") })
        var code = store.newCode(bridgeName: "Test bridge", hosts: [], port: 0)
        server.start()
        defer { server.stop() }
        var port: UInt16?
        for _ in 0..<50 where port == nil {
            port = server.snapshot.port
            try await Task.sleep(for: .milliseconds(100))
        }
        code.bridgeID = UUID()  // so Bonjour can't find it
        code.hosts = ["127.0.0.1"]
        code.port = try #require(port)
        let status = try await BridgeLink(code: code, phoneName: "iPhone").connect(searchFor: .milliseconds(200))
        #expect(status.claude == .signedOut)
        #expect(status.account == .claude)
    }

    @Test func aForgottenPhoneCantConnect() async throws {
        let store = tempStore()
        let server = BridgeServer(
            store: store, bridgeName: "Test bridge", status: { AccountStatus(account: .chatGPT, claude: .ready) },
            handle: { _ in .failed("x") })
        var code = store.newCode(bridgeName: "Test bridge", hosts: [], port: 0)
        _ = store.newCode(bridgeName: "Test bridge", hosts: [], port: 0)  // replaces the unscanned first code
        server.start()
        defer { server.stop() }
        var port: UInt16?
        for _ in 0..<50 where port == nil {
            port = server.snapshot.port
            try await Task.sleep(for: .milliseconds(100))
        }
        code.hosts = ["127.0.0.1"]
        code.port = try #require(port)
        await #expect(throws: (any Error).self) {
            try await BridgeLink(code: code, phoneName: "iPhone").connect(searchFor: .milliseconds(200))
        }
    }
}

/// The phone's data reaches the bridge, Div answers from it, and its changes come back to the phone.
@Suite struct PhoneJobsTests {
    @Test func aSecondPhoneOnTheAccountDoesntSkipTheFirstOnesWrites() async throws {
        let people = PeopleStores(folder: FileManager.default.temporaryDirectory.appending(path: "azfit-people-\(UUID().uuidString)"))
        let jobs = PhoneJobs(div: { throw CancellationError() }, people: people)
        let person = UUID()
        func received(after lastSeq: Int64) async throws -> Int64 {
            let push = SyncPush(batch: SyncBatch(rows: [], lastSeq: lastSeq, more: false), since: 0)
            guard case .synced(let pull) = await jobs.handle(Request(job: .sync(push), person: person)) else { throw CancellationError() }
            return pull.received
        }
        #expect(try await received(after: 500) == 500)
        #expect(try await received(after: 48) == 48)
    }

    @Test func syncThenChatSavesDivsChangesAndTheyComeBack() async throws {
        let phone = try AZStore.inMemory()
        try phone.start(
            Profile(name: "Sam", sex: .male, birthYear: 1996, heightCm: 180, goal: .cut, trainingDays: 4), weightKg: 82,
            today: "2026-11-25")
        let person = try #require(try phone.profile()?.id)
        let answer = """
            {"reply":"Landmine press for two weeks.","changes":[{"type":"swap_exercise","from":"Seated dumbbell shoulder press",
             "to":"Landmine press","weeks":2,"reason":"Shoulder","evidence":[]}],"remember":["Left shoulder tight overhead"]}
            """
        let claude = FakeClaude(answer: answer)
        let people = PeopleStores(folder: FileManager.default.temporaryDirectory.appending(path: "azfit-people-\(UUID().uuidString)"))
        let jobs = PhoneJobs(
            div: { Div(files: divFiles, claude: claude, toolServer: ["/usr/local/bin/div", "tools"]) }, people: people,
            today: { "2026-11-25" })

        func sync() async throws {
            let push = SyncPush(
                batch: try phone.changes(after: try phone.acknowledgedSeq(by: "bridge")), since: try phone.receivedSeq(from: "bridge"))
            guard case .synced(let pull) = await jobs.handle(Request(job: .sync(push), person: person)) else { throw CancellationError() }
            try phone.apply(pull.batch, from: "bridge")
            try phone.setAcknowledged(pull.received, by: "bridge")
        }

        try await sync()
        let bridge = try people.store(for: person)
        #expect(try bridge.records() == phone.records())

        guard case .chat(let reply) = await jobs.handle(Request(job: .chat(ChatRequest(message: "Shoulder hurts")), person: person))
        else { throw CancellationError() }
        #expect(reply.changes.map(\.verdict) == [.propose])  // swaps ask first (D-012)
        let id = try #require(reply.saved.first ?? nil)
        let call = try #require(claude.lastCall)
        let data = try DivJSON.decode(DivData.self, from: try #require(call.files["data.json"]))
        #expect(data.profile.name == "Sam")  // Div read this person, not the sample

        try await sync()
        #expect(try phone.all(DivChange.self).map(\.id) == [id])
        #expect(try phone.all(Memory.self).map(\.text) == ["Left shoulder tight overhead"])

        // Approve on the phone changes the plan there, and the bridge catches up.
        try phone.approve(id, today: "2026-11-25")
        try await sync()
        #expect(try bridge.plan().flatMap(\.exercises).contains { $0.exerciseID == "landmine_press" })
        #expect(try bridge.all(DivChange.self).first?.status == .approved)
    }

    @Test func sessionReviewSavesTheNoteAndLoadsAndTheySyncBack() async throws {
        let phone = try AZStore.inMemory()
        try phone.start(
            Profile(name: "Sam", sex: .male, birthYear: 1996, heightCm: 180, goal: .cut, trainingDays: 4), weightKg: 82,
            today: "2026-11-23")
        let person = try #require(try phone.profile()?.id)
        let push = try #require(try phone.plan().first?.session)
        let workout = try phone.startWorkout(push, today: "2026-11-23")
        for i in 0..<3 {
            try phone.logSet(LoggedSet(workoutID: workout.id, exerciseID: "barbell_bench_press", position: i, loadKg: 80, reps: 8, rir: 2))
        }
        try phone.finishWorkout(workout.id)
        let answer = """
            {"note":"Every set at 8. Up next time.","next_time":[{"exercise":"Barbell bench press","call":"progress",
             "next_load_kg":82.5,"reason":"All sets at the top of the range."}]}
            """
        let people = PeopleStores(folder: FileManager.default.temporaryDirectory.appending(path: "azfit-people-\(UUID().uuidString)"))
        let jobs = PhoneJobs(
            div: { Div(files: divFiles, claude: FakeClaude(answer: answer)) }, people: people, today: { "2026-11-23" })

        func sync() async throws {
            let push = SyncPush(
                batch: try phone.changes(after: try phone.acknowledgedSeq(by: "bridge")), since: try phone.receivedSeq(from: "bridge"))
            guard case .synced(let pull) = await jobs.handle(Request(job: .sync(push), person: person)) else { throw CancellationError() }
            try phone.apply(pull.batch, from: "bridge")
            try phone.setAcknowledged(pull.received, by: "bridge")
        }

        try await sync()
        let outcome = await jobs.handle(Request(job: .sessionReview(SessionReviewRequest(workoutID: workout.id)), person: person))
        #expect(outcome == .sessionReviewed(SessionReviewReply(note: "Every set at 8. Up next time.", applied: 1, proposed: 0)))
        try await sync()
        #expect(try phone.all(Workout.self).first?.divNote == "Every set at 8. Up next time.")
        #expect(try phone.plan().first?.exercises.first?.loadKg == 82.5)
        #expect(try phone.all(DivChange.self).first?.job == "session_review")
    }

    @Test func aLogoutBackupLandsOnAFreshMacAndIsConfirmed() async throws {
        let phone = try AZStore.inMemory()
        try phone.start(
            Profile(name: "Sam", sex: .male, birthYear: 1996, heightCm: 180, goal: .cut, trainingDays: 4), weightKg: 82,
            today: "2026-11-23")
        let person = try #require(try phone.profile()?.id)
        try phone.saveCustomFood(CustomFood(name: "Test bar", servingLabel: "1 bar", kcal: 200, proteinG: 20, carbsG: 22, fatG: 6))
        let snapshot = try phone.snapshot()
        let people = PeopleStores(folder: FileManager.default.temporaryDirectory.appending(path: "azfit-people-\(UUID().uuidString)"))
        let jobs = PhoneJobs(div: { throw CancellationError() }, people: people)

        let outcome = await jobs.handle(Request(job: .logoutBackup(snapshot), person: person))
        #expect(outcome == .backupConfirmed(snapshot.rows.count))
        #expect(try people.store(for: person).customFoods().map(\.name) == ["Test Bar"])
        #expect(await jobs.handle(Request(job: .logoutBackup(snapshot), person: nil)) == .failed("Finish setting up AZfit first."))
    }

    @Test func mealPhotoAndAnswerComeBackWithTotalsFromCode() async throws {
        // The model's items add up to 260, whatever it says elsewhere: the phone logs the code's total (D-010).
        let answer = """
            {"meal_name":"Rice","items":[{"name":"Rice","portion":"1 cup","grams":200,"kcal":260,"protein_g":5,"carbs_g":57,"fat_g":0.6}],
             "kcal_low":230,"kcal_high":300,"confidence":"medium","matched_similar_meal":"","assumptions":[],
             "follow_up_question":"Was there butter?"}
            """
        let ran = Mutex<[String]>([])
        let jobs = PhoneJobs(
            div: { Div(files: divFiles, claude: FakeClaude(answer: answer)) },
            people: PeopleStores(folder: FileManager.default.temporaryDirectory), onRun: { name, _ in ran.withLock { $0.append(name) } })
        let photo = MealPhotoRequest(photo: Data(repeating: 7, count: 100), mediaType: .jpeg)
        guard case .mealEstimated(let first) = await jobs.handle(Request(job: .estimateMeal(photo))) else {
            Issue.record("No estimate")
            return
        }
        #expect(first.totals.kcal == 260)
        #expect(first.estimate.followUpQuestion == "Was there butter?")
        let revision = MealRevisionRequest(previous: first.estimate, question: "Was there butter?", answer: "No")
        guard case .mealEstimated(let second) = await jobs.handle(Request(job: .reviseMeal(revision))) else {
            Issue.record("No revision")
            return
        }
        #expect(second.totals == first.totals)
        #expect(ran.withLock { $0 } == ["estimate_meal", "revise_meal"])
    }

    @Test func mealPhotoSaysWhyItCouldntRun() async {
        let jobs = PhoneJobs(
            div: { throw ClaudeError.notInstalled(.chatGPT) }, people: PeopleStores(folder: FileManager.default.temporaryDirectory))
        let photo = MealPhotoRequest(photo: Data([1]), mediaType: .jpeg)
        #expect(await jobs.handle(Request(job: .estimateMeal(photo))) == .failed("Codex isn't installed on your Mac."))
    }

    @Test func syncNeedsAPerson() async {
        let jobs = PhoneJobs(
            div: { throw ClaudeError.notInstalled(.chatGPT) }, people: PeopleStores(folder: FileManager.default.temporaryDirectory))
        let push = SyncPush(batch: SyncBatch(rows: [], lastSeq: 0, more: false), since: 0)
        #expect(await jobs.handle(Request(job: .sync(push))) == .failed("Finish setting up AZfit first."))
    }
}

@Test func pairingCodeHostsIncludeEveryAddress() {
    #expect(
        HostAddresses.usable(["Mac.local", "", "10.0.0.2", "169.254.1.1", "100.64.0.9", "10.0.0.2"]) == [
            "Mac.local", "10.0.0.2", "100.64.0.9",
        ])
    #expect(HostAddresses.current(hostName: "Mac.local").first == "Mac.local")
}
