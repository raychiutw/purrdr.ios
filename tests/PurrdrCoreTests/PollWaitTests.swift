import PurrdrTestSupport
import Testing

/// 共用等待與下標取值的失敗行為(#1681):逾時、缺一筆都丟錯結束那一條測試,不往下執行。
@Suite("共用等待與取元素")
struct PollWaitTests {
    @Test("條件到期限仍未達成:pollWhile 與 waitUntil 丟 PollTimeoutError,訊息寫明等什麼與多久")
    func timeoutThrows() async {
        let error = await #expect(throws: PollTimeoutError.self) {
            try await pollWhile(waitingFor: "永遠不會好的事", limit: .zero) { true }
        }
        #expect(error?.description.contains("永遠不會好的事") == true)
        #expect(error?.description.contains("0.0 seconds") == true)
        await #expect(throws: PollTimeoutError.self) { try await waitUntil(limit: .zero) { false } }
    }

    @Test("條件成立就返回,期限再短也不丟錯")
    func metConditionReturns() async throws {
        try await pollWhile(limit: .zero) { false }
        try await waitUntil(limit: .zero) { true }
    }

    @Test("waitUntil 的條件取不到那一筆:當成還沒成立,到期限丟逾時")
    func missingElementInConditionKeepsWaiting() async {
        let items: [Bool] = []
        await #expect(throws: PollTimeoutError.self) { try await waitUntil(limit: .zero) { try items.element(at: 0) } }
    }

    @Test("element(at:):範圍內同下標(切片不重新起算),超出範圍丟 MissingElementError")
    func elementAt() throws {
        let items = [10, 20, 30]
        #expect(try items.element(at: 2) == 30)
        #expect(try items[1...].element(at: 1) == 20)
        #expect(throws: MissingElementError.self) { try items.element(at: 3) }
        #expect(throws: MissingElementError.self) { try items[1...].element(at: 0) }
    }
}
