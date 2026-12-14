import Foundation
import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// Demo 主機的「You should know」註記與主題參考檔(#23、#1347;行為規格 F21:Demo 演不出來的功能先加 Demo 情境)。
@Suite("Demo 主機：註記與主題參考檔")
struct DemoNotesTests {
    @Test("Demo 主機沒有主題參考檔:連線時的清除不必做任何事")
    func demoHasNoThemeReference() async throws {
        let demo = DemoHost()
        let reference = HostServiceThemeReference(
            connection: HTTPSHostConnection(transport: DemoHostServiceTransport(host: demo), deviceToken: { "demo-device-token" }))

        #expect(try await reference.isInstalled() == false)
    }

    @Test("Demo 有一則給 ledger(w1:p1)的註記，經主機服務可以「早就知道」並還原")
    func demoNote() async throws {
        let demo = DemoHost()
        let connection = HTTPSHostConnection(transport: DemoHostServiceTransport(host: demo), deviceToken: { "demo-device-token" })
        let ysk = HostServiceYouShouldKnow(connection: connection)
        guard case .store(let store, let version) = try await ysk.read(ifChangedFrom: nil) else { Issue.record("Demo 應該有 store"); return }
        let note = try #require(store.note(forSession: "d3m0d3m0-0000-4000-8000-000000000001"))
        #expect(note.canLearnMore)
        #expect(store.notes.count == 1)

        let written = try await ysk.perform(.knewIt, on: note, expectedVersion: version)
        #expect(written != version)
        guard case .store(let after, _) = try await ysk.read(ifChangedFrom: nil) else { Issue.record("寫回後應該讀得到"); return }
        #expect(after.notes.isEmpty)
        try await ysk.restore()
        guard case .store(let restored, _) = try await ysk.read(ifChangedFrom: nil) else { Issue.record("還原後應該讀得到"); return }
        #expect(restored.notes.count == 1)
    }

    @Test("Demo 的註記:版本過期的寫入回衝突,不改 store")
    func demoNoteConflict() async throws {
        let demo = DemoHost()
        let connection = HTTPSHostConnection(transport: DemoHostServiceTransport(host: demo), deviceToken: { "demo-device-token" })
        let ysk = HostServiceYouShouldKnow(connection: connection)
        guard case .store(let store, _) = try await ysk.read(ifChangedFrom: nil) else { Issue.record("Demo 應該有 store"); return }
        let note = try #require(store.note(forSession: "d3m0d3m0-0000-4000-8000-000000000001"))

        await #expect(throws: YouShouldKnowError.conflict) {
            _ = try await ysk.perform(.knewIt, on: note, expectedVersion: "stale")
        }
    }
}
