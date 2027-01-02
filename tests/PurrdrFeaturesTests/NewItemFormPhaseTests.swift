@testable import PurrdrFeatures
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 新增表單畫骨架、重試還是表單(#1749)。
@Suite("新增表單:現在畫什麼")
struct NewItemFormPhaseTests {
    struct Case: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var hasLoaded = false
        var hasAttempted = true
        var isLoading = false
        var hasFailure = false
        var host: NewItemHostReason?
        var expected: NewItemFormPhase
    }

    @Test("畫什麼", arguments: [
        Case(testDescription: "還沒開始讀:骨架", hasAttempted: false, expected: .loading),
        Case(testDescription: "讀取中:骨架", isLoading: true, expected: .loading),
        Case(testDescription: "主機正在重讀:骨架", host: .connecting, expected: .loading),
        Case(testDescription: "讀取中主機離線:收掉骨架", isLoading: true, host: .offline, expected: .failed),
        Case(testDescription: "讀取失敗:原因與重試", hasFailure: true, expected: .failed),
        Case(testDescription: "讀過但沒有結果(被取消):重試,不停在骨架", expected: .failed),
        Case(testDescription: "讀完:表單", hasLoaded: true, expected: .ready),
        Case(testDescription: "讀完後主機離線:表單留著", hasLoaded: true, hasFailure: true, host: .offline, expected: .ready),
    ])
    func phase(_ item: Case) {
        #expect(
            NewItemFormPhase.of(
                hasLoaded: item.hasLoaded, hasAttempted: item.hasAttempted, isLoading: item.isLoading, hasFailure: item.hasFailure,
                host: item.host) == item.expected)
    }

    @MainActor
    private static func chat() -> NewChatModel {
        NewChatModel(
            launcher: NewChatLauncher(client: HerdrClient(connection: FakeHostConnection()), folders: StubNewChatFolders()),
            folders: StubNewChatFolders())
    }

    @MainActor
    @Test("聊天:讀完才算讀到;主機不能用時讀到的不算,恢復後再讀")
    func chatLoads() async {
        let model = Self.chat()
        model.hostAllowsSubmit = false
        await model.load()
        #expect(model.hasAttemptedLoad && !model.hasLoaded)

        model.hostAllowsSubmit = true
        await model.load()
        #expect(model.hasLoaded && !model.isLoading)
    }
}
