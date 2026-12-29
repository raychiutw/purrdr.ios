import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// 受測的橋接連線:包住假連線,主機服務管理操作依 `status` 回應或丟錯。
private struct ManagedBridge: ForwardingHostConnection, HostServiceManaging {
    let base: any HostConnection
    let status: Result<HostServiceUpdateStatus, any Error>
    func hostServiceUpdateStatus() async throws -> HostServiceUpdateStatus { try status.get() }
    func updateHostService() async throws -> HostServiceUpdateStart { .upToDate(version: "1.0.0") }
    func setHostServiceAutoUpdate(_ enabled: Bool) async throws -> Bool { enabled }
    func reconnectForHostServiceVersion() async throws -> String? { nil }
}

/// 有 Send When Done 佇列的橋接連線:佇列操作轉給假主機佇列。
private struct SendWhenDoneBridge: ForwardingHostConnection, SendWhenDoneHosting {
    let base: any HostConnection
    var queue = FakeSendWhenDoneHost()
    func sendWhenDoneAvailability() async -> SendWhenDoneAvailability { await queue.sendWhenDoneAvailability() }
    func sendWhenDoneQueues() async throws -> [SendWhenDoneQueue] { try await queue.sendWhenDoneQueues() }
    func sendWhenDoneRemove(paneID: String, itemID: String) async throws {
        try await queue.sendWhenDoneRemove(paneID: paneID, itemID: itemID)
    }
    func sendWhenDoneReorder(paneID: String, itemIDs: [String]) async throws {
        try await queue.sendWhenDoneReorder(paneID: paneID, itemIDs: itemIDs)
    }
    func sendWhenDoneChanges() async throws -> AsyncThrowingStream<SendWhenDoneChange, any Error> {
        try await queue.sendWhenDoneChanges()
    }
}

/// 已存的 SSH 主機(舊版 app 升級上來的主機):主機頁「主機服務」區要有安裝或更新入口(#778、#779、A1)。
@MainActor
@Suite("SSH 主機:主機服務安裝入口")
struct SSHHostServiceEntryTests {
    static let studio = HostConfiguration(
        name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "demo"),
        herdr: HerdrInstallation(session: "work"), operatingSystem: .macOS, hostKeyPin: HostsModelTests.pin)

    static func model(_ status: Result<HostServiceUpdateStatus, any Error>) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [studio]
        let bridge = ManagedBridge(base: FakeHostConnection(), status: status)
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: BridgesByAddress(["studio-mac": bridge]).access(),
            makeChannel: ChannelFactory().make)
        model.load()
        return model
    }

    static func content(
        _ status: Result<HostServiceUpdateStatus, any Error>
    ) async throws -> (content: HostServiceStatusModel.Content, hasInstaller: Bool, showsSection: Bool) {
        let model = Self.model(status)
        let models = try #require(HostStatusCache().models(for: Self.studio.id, hosts: model), "SSH 主機沒有主機服務區塊的 model")
        let service = try #require(models.hostService)
        await service.refresh()
        return (service.content, model.hostServiceInstaller(for: Self.studio) != nil, model.overview?.showsHostService ?? false)
    }

    @Test("沒裝主機服務:有入口,而且要自動詢問")
    func notInstalled() async throws {
        let result = try await Self.content(.failure(HostServiceBridgeError.notInstalled))
        #expect(result.showsSection)
        #expect(HostHomeLayout.offersHostServiceInstall(content: result.content, hasInstaller: result.hasInstaller))
        #expect(HostHomeLayout.needsHostServiceUpgrade(content: result.content))
    }

    @Test("主機服務太舊(橋接指令不認得):有入口,而且要自動詢問")
    func tooOldBridge() async throws {
        let result = try await Self.content(.failure(HostServiceBridgeError.updateRequired))
        #expect(result.showsSection)
        #expect(HostHomeLayout.offersHostServiceInstall(content: result.content, hasInstaller: result.hasInstaller))
        #expect(HostHomeLayout.needsHostServiceUpgrade(content: result.content))
    }

    @Test("主機服務太舊(握手版本不足):有入口")
    func tooOldHandshake() async throws {
        let result = try await Self.content(
            .failure(HostServiceError.hostServiceUpdateRequired(.paneRead, installedVersion: "0.3.0")))
        #expect(HostHomeLayout.offersHostServiceInstall(content: result.content, hasInstaller: result.hasInstaller))
    }

    @Test("裝置權杖被撤銷:有入口(重跑安裝流程重新配對)")
    func revoked() async throws {
        let result = try await Self.content(.failure(HostServiceError.deviceTokenRevoked))
        #expect(HostHomeLayout.offersHostServiceInstall(content: result.content, hasInstaller: result.hasInstaller))
    }

    @Test("主機服務正常:有區塊,但不自動詢問、沒有安裝入口")
    func healthy() async throws {
        let ok = HostServiceUpdateStatus(installedVersion: "1.0.0", updateAvailable: false, autoUpdate: true)
        let result = try await Self.content(.success(ok))
        #expect(result.showsSection)
        #expect(!HostHomeLayout.offersHostServiceInstall(content: result.content, hasInstaller: result.hasInstaller))
        #expect(!HostHomeLayout.needsHostServiceUpgrade(content: result.content))
    }

    @Test("自動詢問的去處:SSH 到安裝流程,HTTPS 到說明頁,沒地方帶就不問(不會空白頁、也不記成已問過)")
    func upgradePromptDestination() {
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: true, hasUpdateInstructions: false) == .install)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: false, hasUpdateInstructions: true) == .updateInstructions)
        #expect(HostHomeLayout.upgradePromptDestination(hasInstaller: false, hasUpdateInstructions: false) == nil)
    }

    @Test("錯誤說明:沒裝、太舊、配對逾時、失敗都有白話說明與下一步,不是「Couldn’t reach this host」")
    func bridgeErrorsHavePlainText() {
        let generic = HostErrorText.message(for: HostServiceBridgeError.failed(exitCode: 1, message: ""))
        for error in [HostServiceBridgeError.notInstalled, .updateRequired, .pairingTimedOut, .failed(exitCode: 1, message: "x")] {
            #expect(HostErrorText.message(for: error) != "Couldn’t reach this host. Try again.", "\(error)")
        }
        #expect(HostErrorText.message(for: HostServiceBridgeError.notInstalled).contains("Install or Update the Host Service"))
        #expect(HostErrorText.message(for: HostServiceBridgeError.updateRequired).contains("Install or Update the Host Service"))
        #expect(!generic.contains("SSH") && !generic.contains("exit"))
    }

    @Test("沒有連線方式資訊的錯誤說明不提 HTTPS 或指令頁(SSH 主機也會看到)")
    func unsupportedTextIsNeutral() {
        let unsupported = HostErrorText.message(for: HostServiceError.unsupported("x"))
        let needsUpdate = HostErrorText.message(for: HostServiceError.hostServiceUpdateRequired(.paneRead, installedVersion: "0.3.0"))
        #expect(!unsupported.contains("HTTPS"))
        #expect(!needsUpdate.contains("shows the command"))
    }

    @Test("權杖被撤銷:狀態標記要重新連線;按「重新連線」清掉舊權杖(下次經 SSH 重新配對),只對 SSH 主機")
    func revokedTokenCanBeRepaired() async throws {
        let store = MemoryHostStore()
        store.hosts = [Self.studio]
        let tokens = InMemoryDeviceTokenStore(tokens: [Self.studio.id: "revoked-token"])
        let bridge = ManagedBridge(base: FakeHostConnection(), status: .failure(HostServiceError.deviceTokenRevoked))
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(),
            hostService: HostServiceAccess.ungated(tokens: tokens, makeBridgeConnection: { _, _ in bridge }),
            makeChannel: ChannelFactory().make)
        model.load()
        let service = try #require(HostStatusCache().models(for: Self.studio.id, hosts: model)?.hostService)
        await service.refresh()
        #expect(service.needsRepairing)

        model.resetHostServicePairing(for: Self.studio.id)
        #expect(try tokens.deviceToken(for: Self.studio.id) == nil)
    }

    @Test("立即更新前的確認:有 Agent 在工作時先說會中斷")
    func updateConfirmationMentionsWorkingAgents() {
        #expect(HostServiceUpdateConfirmation.message(workingAgents: 2).contains("2"))
        #expect(HostServiceUpdateConfirmation.message(workingAgents: 2).contains("interrupt"))
        #expect(!HostServiceUpdateConfirmation.message(workingAgents: 0).contains("interrupt"))
    }

    @Test("聊天讀得到主機佇列裡既有的訊息,而且刪得掉(SSH 經橋接,#1718)")
    func existingQueuedMessagesCanStillBeDeleted() async throws {
        let store = MemoryHostStore()
        store.hosts = [Self.studio]
        let item = SendWhenDoneItem(id: "q1", text: "舊版 app 排的訊息", expectedSession: "s-1")
        let queue = FakeSendWhenDoneHost(queues: [SendWhenDoneQueue(paneID: "w1:p1", items: [item])])
        let bridges = BridgesByAddress(["studio-mac": SendWhenDoneBridge(base: FakeHostConnection(), queue: queue)])
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), hostService: bridges.access(), makeChannel: ChannelFactory().make)
        model.load()
        let chat = model.member(for: .host(Self.studio.id)).conversation(ChatRoute(host: .host(Self.studio.id), paneID: "w1:p1"), sessionID: nil)
        let loaded = try #require(chat.sendWhenDoneQueue, "聊天沒有讀主機佇列")
        let running = Task { await loaded.run() }
        defer { running.cancel() }
        try await waitUntil { await MainActor.run { loaded.hasLoaded } }
        #expect(loaded.items == [item])

        await loaded.remove("q1")

        #expect(await queue.calls.contains(.remove(paneID: "w1:p1", itemID: "q1")))
        try await waitUntil { await MainActor.run { loaded.items.isEmpty } }
    }

    @Test("提問草稿存在各主機自己的資料夾:app 重開還在、一台的清理不動另一台的(B6)")
    func questionDraftsArePerHostAndDurable() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "drafts-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let other = HostConfiguration(
            name: "Lab", endpoint: SSHEndpoint(host: "lab", username: "demo"), operatingSystem: .linux, hostKeyPin: HostsModelTests.pin)
        let store = MemoryHostStore()
        store.hosts = [Self.studio, other]
        let bridges = BridgesByAddress(["studio-mac": InMemoryHostService.unreachable().connection(), "lab": InMemoryHostService.unreachable().connection()])
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: bridges.access(), questionDraftsDirectory: root,
            answerHoldSleep: Sleeping.task, makeChannel: ChannelFactory().make)
        model.load()

        let session = QuestionAnswerSession(content: .init(questions: []))
        let studioStore = FileQuestionDraftStore(directory: HostsModel.questionDraftsFolder(root, host: Self.studio.id))
        studioStore.save(session, requestID: "r1")
        let labStore = FileQuestionDraftStore(directory: HostsModel.questionDraftsFolder(root, host: other.id))

        #expect(studioStore.storedRequestIDs() == ["r1"])
        #expect(labStore.storedRequestIDs().isEmpty, "另一台主機看得到這台的草稿(pruneDrafts 會誤刪)")
        #expect(model.member(for: .host(Self.studio.id)).agentRequests?.hasDraftStore == true, "正式組合沒有接草稿存放")
        #expect(model.member(for: .host(Self.studio.id)).agentRequests?.holdsNewRequests == true, "時鐘沒有接到請求 model(#1705)")
    }
}
