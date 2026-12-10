import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 「You should know」註記(#23,#37 故事 49–50、#783):經主機服務讀 store,動作寫回前每台主機個別同意，可撤掉。
/// 主機端是 `FakeYouShouldKnowHost`(照主機服務的版本、compare-and-swap、衝突規則在記憶體演出)。
@MainActor
@Suite("You should know 註記")
struct YouShouldKnowModelTests {
    static let sessionA = "1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed"
    static let sessionB = "6ec0bd7f-11c0-43da-975e-2a8ad9ebae0b"
    static let store = """
        {"sessions":[
          {"id":"\(sessionB)","tag":"Heads up","view":{"kind":"explained","line":"Worktrees share objects","text":"One store.","shownAt":1763300000000}},
          {"id":"\(sessionA)","view":{"kind":"offer","line":"Tests run in parallel","explanation":"Use .serialized.","shownAt":1763290000000}}
        ],"known":[],"typedPastInARow":2,"looksToSkip":1}
        """

    let consent = InMemoryHostWriteConsentStore()

    func model(_ host: FakeYouShouldKnowHost) -> YouShouldKnowModel {
        YouShouldKnowModel(host: host, hostID: "mac", consent: consent, sleep: { _ in })
    }

    func known(_ host: FakeYouShouldKnowHost) throws -> [String]? {
        let text = try #require(host.text)
        return (try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])?["known"] as? [String]
    }

    @Test("沒有 store(plugin 沒開):沒有註記，也不報錯")
    func noStore() async {
        let model = model(FakeYouShouldKnowHost(store: nil))
        await model.refresh()
        #expect(model.notes.isEmpty)
        #expect(model.message == nil)
    }

    @Test("讀到註記(新→舊),以完整 session id 配對聊天")
    func readsNotes() async throws {
        let model = model(FakeYouShouldKnowHost(store: Self.store))
        await model.refresh()
        #expect(model.notes.map(\.sessionID) == [Self.sessionB, Self.sessionA])
        #expect(model.note(forSession: Self.sessionA)?.line == "Tests run in parallel")
        #expect(model.count(inSessions: [Self.sessionA, "other"]) == 1)
    }

    @Test("第一次動作先問同意;確認前主機不變,確認後寫回並帶讀到的版本")
    func asksConsentBeforeWriting() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store)
        let model = model(host)
        await model.refresh()
        let readVersion = try #require(host.version)
        let note = try #require(model.note(forSession: Self.sessionA))

        await model.perform(.knewIt, on: note)
        #expect(model.pendingConsent?.action == .knewIt)
        #expect(host.performed.isEmpty)
        #expect(host.version == readVersion)

        await model.confirmConsent()
        #expect(model.pendingConsent == nil)
        #expect(consent.isGranted(YouShouldKnowFeature.id, host: "mac"))
        #expect(try known(host) == ["Tests run in parallel"])
        #expect(host.performed == [.init(action: .knewIt, sessionID: Self.sessionA, expectedVersion: readVersion)])
        #expect(model.note(forSession: Self.sessionA) == nil)
    }

    @Test("acceptConsent 同步取走確認狀態(#1002):回傳前 pendingConsent 已清、同意已記,寫入在回傳的 Task 裡")
    func acceptConsentTakesStateSynchronously() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store)
        let model = model(host)
        await model.refresh()
        await model.perform(.knewIt, on: try #require(model.note(forSession: Self.sessionA)))

        let task = model.acceptConsent()

        #expect(model.pendingConsent == nil)
        #expect(consent.isGranted(YouShouldKnowFeature.id, host: "mac"))
        await task?.value
        #expect(host.performed.count == 1)
        #expect(model.acceptConsent() == nil)
    }

    @Test("取消同意：不寫入，註記還在")
    func cancelConsent() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store)
        let model = model(host)
        await model.refresh()
        await model.perform(.dismiss, on: try #require(model.note(forSession: Self.sessionA)))
        model.cancelConsent()
        #expect(model.pendingConsent == nil)
        #expect(host.performed.isEmpty)
        #expect(model.notes.count == 2)
    }

    @Test("主機的協定能做哪些動作由主機決定:真的主機服務只有「早就知道」")
    func canPerformFollowsHost() async {
        let all = model(FakeYouShouldKnowHost(store: Self.store))
        #expect(all.canPerform(.dismiss) && all.canPerform(.learnMore) && all.canPerform(.knewIt))
        let serviceOnly = model(FakeYouShouldKnowHost(store: Self.store, supported: [.knewIt]))
        #expect(serviceOnly.canPerform(.knewIt))
        #expect(!serviceOnly.canPerform(.dismiss) && !serviceOnly.canPerform(.learnMore))
    }

    @Test("主機不支援的動作:不送出,說明原因")
    func unsupportedActionIsNotSent() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store, supported: [.knewIt])
        consent.grant(YouShouldKnowFeature.id, host: "mac")
        let model = model(host)
        await model.refresh()
        await model.perform(.dismiss, on: try #require(model.note(forSession: Self.sessionA)))
        #expect(host.performed.isEmpty)
        #expect(model.message != nil)
        #expect(model.notes.count == 2)
    }

    @Test("已同意：深入了解直接寫回，註記換成說明")
    func learnMoreWhenGranted() async throws {
        consent.grant(YouShouldKnowFeature.id, host: "mac")
        let model = model(FakeYouShouldKnowHost(store: Self.store))
        await model.refresh()
        await model.perform(.learnMore, on: try #require(model.note(forSession: Self.sessionA)))
        #expect(model.pendingConsent == nil)
        let note = try #require(model.note(forSession: Self.sessionA))
        #expect(note.kind == .explained)
        #expect(note.explanation == "Use .serialized.")
    }

    @Test("註記已被換掉：不寫，說明並重新讀取")
    func staleNote() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store)
        consent.grant(YouShouldKnowFeature.id, host: "mac")
        let model = model(host)
        await model.refresh()
        var note = try #require(model.note(forSession: Self.sessionA))
        note.shownAt = 1
        await model.perform(.knewIt, on: note)
        #expect(model.message != nil)
        #expect(try known(host) == [])
    }

    @Test("衝突(plugin 剛好同時寫入):重讀、註記還是同一則就重新套用、再送一次(用新版本)")
    func conflictIsRereadAndRetriedOnce() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store)
        consent.grant(YouShouldKnowFeature.id, host: "mac")
        let model = model(host)
        await model.refresh()
        let firstVersion = try #require(host.version)
        // plugin 在 app 讀完之後改了無關的欄位(版本因此變了,註記沒變)。
        host.editFromPluginBeforeNextWrite(Self.store.replacingOccurrences(of: "\"looksToSkip\":1", with: "\"looksToSkip\":3"))

        await model.perform(.knewIt, on: try #require(model.note(forSession: Self.sessionA)))

        let performed = host.performed
        #expect(performed.count == 2)
        #expect(performed.first?.expectedVersion == firstVersion)
        #expect(performed.last?.expectedVersion != firstVersion)
        #expect(model.message == nil)
        #expect(try known(host) == ["Tests run in parallel"])
        #expect(model.note(forSession: Self.sessionA) == nil)
    }

    @Test("衝突後註記已被 plugin 換掉:不再送,說明註記變了")
    func conflictThenNoteChangedStopsRetry() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store)
        consent.grant(YouShouldKnowFeature.id, host: "mac")
        let model = model(host)
        await model.refresh()
        host.editFromPluginBeforeNextWrite(Self.store.replacingOccurrences(of: "Tests run in parallel", with: "Something newer"))

        await model.perform(.knewIt, on: try #require(model.note(forSession: Self.sessionA)))

        #expect(host.performed.count == 1)
        #expect(model.message == YouShouldKnowModel.describe(YouShouldKnowError.noteChanged))
        #expect(model.note(forSession: Self.sessionA)?.line == "Something newer")
    }

    @Test("連續兩次衝突:放棄,說明同時更新、沒有改任何東西")
    func secondConflictGivesUp() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store)
        consent.grant(YouShouldKnowFeature.id, host: "mac")
        let model = model(host)
        await model.refresh()
        host.conflictNextWrites(2)

        await model.perform(.knewIt, on: try #require(model.note(forSession: Self.sessionA)))

        #expect(host.performed.count == 2)
        #expect(model.message == YouShouldKnowModel.describe(YouShouldKnowError.conflict))
        #expect(try known(host) == [])
        #expect(model.note(forSession: Self.sessionA) != nil)
    }

    @Test("唯讀裝置的寫入被拒:不改 store,說明")
    func readOnlyDeviceRejectsWrite() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store)
        host.failNextWrite(with: HostServiceError.readOnlyDevice)
        consent.grant(YouShouldKnowFeature.id, host: "mac")
        let model = model(host)
        await model.refresh()
        await model.perform(.knewIt, on: try #require(model.note(forSession: Self.sessionA)))
        #expect(model.message != nil)
        #expect(try known(host) == [])
        #expect(model.notes.count == 2)
    }

    @Test("撤掉 Purrdr 的修改：store 回到第一次寫回前、撤銷同意")
    func undoChanges() async throws {
        let host = FakeYouShouldKnowHost(store: Self.store)
        consent.grant(YouShouldKnowFeature.id, host: "mac")
        let model = model(host)
        await model.refresh()
        await model.perform(.knewIt, on: try #require(model.note(forSession: Self.sessionB)))
        #expect(model.isGranted)

        await model.undoChanges()
        #expect(!model.isGranted)
        #expect(!consent.isGranted(YouShouldKnowFeature.id, host: "mac"))
        #expect(host.text == Self.store)
        #expect(model.notes.count == 2)
    }
}
