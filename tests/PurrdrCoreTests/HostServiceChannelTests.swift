import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import Testing

/// 主機服務的更新頻道(#883、raychiutw/purrdr.host#190):協定對應、功能旗標門檻、切換規則與畫面 model。
/// 不切任何真實主機的頻道:全部對假的主機服務。
@MainActor
@Suite("主機服務更新頻道(#883)")
struct HostServiceChannelTests {
    nonisolated static let stableStatus = #"""
        {"type":"host_service.status.result","installed_version":"0.22.0","latest_version":"0.22.0","update_available":false,"auto_update":true,"channel":"stable"}
        """#
    nonisolated static let betaStatus = #"""
        {"type":"host_service.status.result","installed_version":"0.23.0-beta.3","latest_version":"0.23.0-beta.4","update_available":true,"auto_update":true,"channel":"beta"}
        """#
    nonisolated static let noChannelStatus = #"""
        {"type":"host_service.status.result","installed_version":"0.22.0","latest_version":"0.22.0","update_available":false,"auto_update":true}
        """#

    private static func start(
        status: String = stableStatus, features: [String]? = ["conversation_channel", "update_channel"],
        _ change: @escaping @Sendable (inout FakeHostService.Settings) -> Void = { _ in }
    ) async throws -> FakeHostService {
        let service = try await FakeHostService.start(.init(hostServiceVersion: "0.23.0"))
        service.update {
            $0.hostServiceStatusReply = status
            $0.features = features
            change(&$0)
        }
        return service
    }

    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    private static func model(_ service: FakeHostService, app: AppEnvironment = .beta) -> HostServiceStatusModel {
        HostServiceStatusModel(connection: connection(service), appEnvironment: app)
    }

    // MARK: 協定與連線

    @Test("狀態帶出頻道;舊版主機沒有 channel 欄位時是 nil")
    func statusCarriesChannel() async throws {
        let beta = try await Self.start(status: Self.betaStatus)
        let old = try await Self.start(status: Self.noChannelStatus, features: nil)
        defer { Task { await beta.stop(); await old.stop() } }

        #expect(try await Self.connection(beta).hostServiceUpdateStatus().channel == .beta)
        #expect(try await Self.connection(old).hostServiceUpdateStatus().channel == nil)
    }

    @Test("切換頻道:送 host_service.set_channel 帶頻道,回傳主機回報的頻道")
    func setChannelSendsMessage() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }

        let result = try await Self.connection(service).setHostServiceChannel(.beta)

        #expect(result == .beta)
        let sent = service.messages(ofType: "host_service.set_channel")
        #expect(sent.count == 1)
        #expect(sent.first?["channel"] as? String == "beta")
    }

    @Test("主機沒宣告 update_channel:不送出,要求更新主機服務")
    func setChannelNeedsFeatureFlag() async throws {
        let service = try await Self.start(features: ["conversation_channel"])
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.updateChannel, installedVersion: "0.23.0")) {
            try await Self.connection(service).setHostServiceChannel(.beta)
        }
        #expect(service.messages(ofType: "host_service.set_channel").isEmpty)
    }

    @Test("唯讀裝置:切換被拒,錯誤種類是 readOnlyDevice")
    func setChannelReadOnly() async throws {
        let service = try await Self.start { $0.readOnlyTokens = ["token-ok"] }
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.readOnlyDevice) { try await Self.connection(service).setHostServiceChannel(.beta) }
    }

    // MARK: 規則

    @Test("只有 beta app 在 stable 主機上提供「加入 beta」;beta 主機在任何 app 都能切回 stable")
    func offerRules() {
        #expect(HostChannelOffer.action(current: .stable, app: .beta) == .joinBeta)
        #expect(HostChannelOffer.action(current: .stable, app: .production) == nil)
        #expect(HostChannelOffer.action(current: .beta, app: .beta) == .backToStable)
        #expect(HostChannelOffer.action(current: .beta, app: .production) == .backToStable)
    }

    @Test("確認文字:說明 beta 較早收到新版但可能不穩;切回 stable 不會馬上降版")
    func confirmationTexts() {
        #expect(HostChannelOffer.message(for: .joinBeta).contains("earlier"))
        #expect(HostChannelOffer.message(for: .backToStable).contains("won’t go back"))
    }

    // MARK: 畫面 model

    @Test("beta app + stable 主機:顯示頻道與「加入 beta」;確認後切換,狀態換成 beta")
    func joinBeta() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()

        #expect(model.channelRow == .init(current: .stable, action: .joinBeta, isEnabled: true))

        service.update { $0.hostServiceStatusReply = Self.betaStatus }
        await model.setChannel(.beta)

        #expect(service.messages(ofType: "host_service.set_channel").count == 1)
        #expect(model.channelRow?.current == .beta)
        #expect(model.channelRow?.action == .backToStable)
    }

    @Test("正式版 app + stable 主機:顯示頻道,沒有加入 beta")
    func productionAppHasNoJoinBeta() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let model = Self.model(service, app: .production)

        await model.refresh()

        #expect(model.channelRow == .init(current: .stable, action: nil, isEnabled: true))
    }

    @Test("正式版 app 也能把 beta 主機切回 stable")
    func productionAppCanReturnToStable() async throws {
        let service = try await Self.start(status: Self.betaStatus)
        defer { Task { await service.stop() } }
        let model = Self.model(service, app: .production)
        await model.refresh()

        #expect(model.channelRow?.action == .backToStable)
        service.update { $0.hostServiceStatusReply = Self.stableStatus }
        await model.setChannel(.stable)

        #expect(service.messages(ofType: "host_service.set_channel").first?["channel"] as? String == "stable")
        #expect(model.channelRow?.current == .stable)
    }

    @Test("舊版主機(沒有 update_channel 旗標):不顯示頻道區,也不送切換")
    func oldHostHidesChannel() async throws {
        let service = try await Self.start(status: Self.noChannelStatus, features: ["conversation_channel"])
        defer { Task { await service.stop() } }
        let model = Self.model(service)

        await model.refresh()
        await model.setChannel(.beta)

        #expect(model.channelRow == nil)
        #expect(service.messages(ofType: "host_service.set_channel").isEmpty)
    }

    @Test("唯讀裝置:顯示頻道但停用切換,不送出")
    func readOnlyDisablesSwitch() async throws {
        let service = try await Self.start { $0.readOnlyTokens = ["token-ok"] }
        defer { Task { await service.stop() } }
        let model = Self.model(service)

        await model.refresh()
        await model.setChannel(.beta)

        #expect(model.channelRow == .init(current: .stable, action: .joinBeta, isEnabled: false))
        #expect(service.messages(ofType: "host_service.set_channel").isEmpty)
    }

    @Test("切換失敗:頻道不變,留下說明")
    func failureKeepsChannel() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()
        service.update { $0.hostServiceErrorCode = "host_service_not_installed" }

        await model.setChannel(.beta)

        #expect(model.channelRow?.current == .stable)
        #expect(model.channelError != nil)
    }
}
