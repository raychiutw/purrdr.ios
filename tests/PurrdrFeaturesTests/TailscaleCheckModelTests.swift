import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

@MainActor
@Suite("Tailscale SSH check mode 提示")
struct TailscaleCheckModelTests {
    static let url = URL(string: "https://login.tailscale.com/a/1a2b3c4d5e6f7")!
    static let otherURL = URL(string: "https://login.tailscale.com/a/9z8y7x")!
    static let studio = SSHEndpoint(host: "studio.tail1234.ts.net", username: "me")
    static let box = SSHEndpoint(host: "box.tail1234.ts.net", username: "me")

    @Test("主機通道回報要驗證：顯示驗證網址;驗證完(回報結束)就收起")
    func showsAndDismissesPrompt() async throws {
        let model = TailscaleCheckModel()
        let prompt = TailscaleCheckPrompt(endpoint: Self.studio, url: Self.url) {}

        model.observer(.waiting(prompt))
        try await waitUntil { !model.requests.isEmpty }
        #expect(model.requests == [TailscaleCheckRequest(endpoint: Self.studio, url: Self.url)])

        model.observer(.ended(prompt.id))
        try await waitUntil { model.requests.isEmpty }
    }

    @Test("兩台同時要求:兩台都在;一台結束(完成或逾時)不影響另一台")
    func twoHostsAreIndependent() async throws {
        let model = TailscaleCheckModel()
        let studio = TailscaleCheckPrompt(endpoint: Self.studio, url: Self.url) {}
        let box = TailscaleCheckPrompt(endpoint: Self.box, url: Self.otherURL) {}

        model.observer(.waiting(studio))
        model.observer(.waiting(box))
        try await waitUntil { model.requests.map(\.url).contains(Self.otherURL) }
        #expect(model.requests.map(\.endpoint) == [Self.studio, Self.box])

        model.observer(.ended(studio.id))
        try await waitUntil { model.requests.map(\.endpoint) == [Self.box] }
        #expect(model.requests.map(\.url) == [Self.otherURL])
    }

    @Test("取消只取消那一台:立即收起,另一台照舊")
    func cancelStopsOnlyThatHost() async throws {
        let model = TailscaleCheckModel()
        let cancelled = Mutex<[String]>([])
        model.observer(.waiting(TailscaleCheckPrompt(endpoint: Self.studio, url: Self.url) { cancelled.withLock { $0.append("studio") } }))
        model.observer(.waiting(TailscaleCheckPrompt(endpoint: Self.box, url: Self.otherURL) { cancelled.withLock { $0.append("box") } }))
        try await waitUntil { model.requests.map(\.url).contains(Self.otherURL) }

        await model.cancel(Self.studio)

        #expect(model.requests.map(\.endpoint) == [Self.box])
        #expect(cancelled.withLock { $0 } == ["studio"])
    }

    @Test("同一台主機的兩條連線只列一筆;一條結束仍在等另一條;取消兩條都停")
    func sameHostIsOneRequest() async throws {
        let model = TailscaleCheckModel()
        let cancelled = Mutex<[String]>([])
        let first = TailscaleCheckPrompt(endpoint: Self.studio, url: Self.url) { cancelled.withLock { $0.append("first") } }
        let second = TailscaleCheckPrompt(endpoint: Self.studio, url: Self.otherURL) { cancelled.withLock { $0.append("second") } }
        let third = TailscaleCheckPrompt(endpoint: Self.studio, url: Self.url) { cancelled.withLock { $0.append("third") } }
        model.observer(.waiting(first))
        model.observer(.waiting(second))
        try await waitUntil { model.requests.map(\.url) == [Self.otherURL] }

        model.observer(.ended(second.id))
        try await waitUntil { model.requests.map(\.url) == [Self.url] }

        model.observer(.waiting(third))
        model.observer(.waiting(TailscaleCheckPrompt(endpoint: Self.box, url: Self.otherURL) {}))
        try await waitUntil { model.requests.count == 2 }
        await model.cancel(Self.studio)

        #expect(model.requests.map(\.endpoint) == [Self.box])
        #expect(cancelled.withLock { $0.sorted() } == ["first", "third"])
    }

    @Test("提示寫主機:已存的用使用者取的名稱,還沒存的顯示位址(非 22 埠帶埠號)")
    func namesTheHost() {
        let saved = HostsModelTests.studio
        let endpoint = saved.ssh!.endpoint

        #expect(TailscaleCheckRequest.hostName(for: endpoint, among: [saved]) == saved.name)
        #expect(TailscaleCheckRequest.hostName(for: Self.box, among: [saved]) == "box.tail1234.ts.net")
        #expect(
            TailscaleCheckRequest.hostName(for: SSHEndpoint(host: "10.0.0.2", port: 2222, username: "me"), among: [saved])
                == "10.0.0.2:2222")
        #expect(TailscaleCheckRequest.hostName(for: nil, among: [saved]) == "Demo Host")
    }

    @Test("提示印出來不帶登入網址(記錄不留代碼)")
    func promptNeverPrintsTheURL() {
        let prompt = TailscaleCheckPrompt(endpoint: Self.studio, url: Self.url) {}

        for text in ["\(prompt)", String(reflecting: prompt), String(describing: TailscaleCheckEvent.waiting(prompt))] {
            #expect(!text.contains("1a2b3c4d5e6f7"), "\(text)")
        }
        var dumped = ""
        dump(prompt, to: &dumped)
        #expect(!dumped.contains("1a2b3c4d5e6f7"), "\(dumped)")
    }

    @Test("取消後連線失敗：Agent 列表說明是取消了 Tailscale 驗證")
    func cancelledCheckExplainedInAgentList() async {
        let store = MemoryHostStore()
        store.hosts = [HostsModelTests.studio]
        let host = FakeHost()
        await host.failConnection(with: SSHConnectionError.tailscaleCheckCancelled)
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory(host).make)

        model.load()
        await model.agentList.load()

        #expect(model.agentList.list(for: model.selection)?.phase == .failed("Tailscale sign-in was canceled. Try again when you’re ready to sign in."))
    }

    @Test("一直沒完成驗證：Agent 列表說明 Tailscale 驗證逾時")
    func timedOutCheckExplainedInAgentList() async {
        let store = MemoryHostStore()
        store.hosts = [HostsModelTests.studio]
        let host = FakeHost()
        await host.failConnection(with: SSHConnectionError.tailscaleCheckTimedOut)
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory(host).make)

        model.load()
        await model.agentList.load()

        #expect(model.agentList.list(for: model.selection)?.phase == .failed("The Tailscale sign-in wasn’t finished in time. Try again."))
    }

}
