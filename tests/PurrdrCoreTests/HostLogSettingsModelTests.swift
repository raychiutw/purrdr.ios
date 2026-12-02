import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 主機首頁的事件日誌與 hook 設定(#784):用量、改期限、清除、單獨關閉 hook;關閉與清除要確認，唯讀裝置不能改。
@MainActor
@Suite("主機首頁：事件日誌與 hook 設定")
struct HostLogSettingsModelTests {
    private static let retentionDays90 = #"{"type":"journal.set_retention.result","journal":{"retention":"days_90","used_bytes":1048576,"capacity_bytes":2147483648}}"#
    private static let retentionOff = #"{"type":"journal.set_retention.result","journal":{"retention":"off","used_bytes":0,"capacity_bytes":2147483648}}"#

    private static func start(
        _ replies: [String: [String]] = [:], version: String = "0.19.0", readOnly: Bool = false
    ) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: version)
        settings.usageReplies = replies
        if readOnly { settings.readOnlyTokens = ["token-ok"] }
        return try await FakeHostService.start(settings)
    }

    private static func model(_ service: FakeHostService) -> HostLogSettingsModel {
        HostLogSettingsModel(connection: HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }))
    }

    @Test("讀狀態：日誌用量與 hook 狀態都讀到，可以修改")
    func refreshLoadsJournalAndHooks() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let model = Self.model(service)

        await model.refresh()

        #expect(model.content == .loaded(JournalState(retention: .days30, usedBytes: 1_048_576, capacityBytes: 2_147_483_648)))
        #expect(model.hooks == ClaudeHooksState(isActive: true, claudeFound: true))
        #expect(model.canChange)
        #expect(!model.isReadOnly)
    }

    @Test("主機服務太舊：顯示需要更新，不送任何訊息")
    func oldHostService() async throws {
        let service = try await Self.start(version: "0.18.0")
        defer { Task { await service.stop() } }
        let model = Self.model(service)

        await model.refresh()

        #expect(model.content == .needsNewerHostService)
        #expect(!model.canChange)
        #expect(service.messages(ofType: "journal.status").isEmpty)
    }

    @Test("改期限：直接送出，畫面顯示主機回報的期限")
    func chooseRetention() async throws {
        let service = try await Self.start(["journal.set_retention": [Self.retentionDays90]])
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()

        await model.chooseRetention(.days90)

        #expect(service.messages(ofType: "journal.set_retention").first?["retention"] as? String == "days_90")
        guard case .loaded(let state) = model.content else { Issue.record("沒有狀態"); return }
        #expect(state.retention == .days90)
        #expect(model.pendingConfirmation == nil)
    }

    @Test("選目前的期限：不送出")
    func chooseCurrentRetention() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()

        await model.chooseRetention(.days30)

        #expect(service.messages(ofType: "journal.set_retention").isEmpty)
    }

    @Test("選關閉：先等確認，確認前不送出;確認後才送 off")
    func turnOffNeedsConfirmation() async throws {
        let service = try await Self.start(["journal.set_retention": [Self.retentionOff]])
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()

        await model.chooseRetention(.off)

        #expect(model.pendingConfirmation == .turnOffJournal)
        #expect(service.messages(ofType: "journal.set_retention").isEmpty)

        await model.confirm()

        #expect(service.messages(ofType: "journal.set_retention").first?["retention"] as? String == "off")
        guard case .loaded(let state) = model.content else { Issue.record("沒有狀態"); return }
        #expect(state.retention == .off)
        #expect(model.pendingConfirmation == nil)
    }

    @Test("取消確認：什麼都不送")
    func cancelSendsNothing() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()
        await model.chooseRetention(.off)

        model.cancelConfirmation()
        await model.confirm()

        #expect(model.pendingConfirmation == nil)
        #expect(service.messages(ofType: "journal.set_retention").isEmpty)
    }

    @Test("清除：先等確認;確認後送 journal.clear 並顯示清除後的用量")
    func clearNeedsConfirmation() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()

        model.requestClear()

        #expect(model.pendingConfirmation == .clearJournal)
        #expect(service.messages(ofType: "journal.clear").isEmpty)

        await model.confirm()

        #expect(service.messages(ofType: "journal.clear").count == 1)
        guard case .loaded(let state) = model.content else { Issue.record("沒有狀態"); return }
        #expect(state.usedBytes == 32)
        #expect(model.pendingConfirmation == nil)
    }

    @Test("日誌已關閉：不能清除")
    func cannotClearWhenOff() async throws {
        let offStatus = #"{"type":"journal.status.result","journal":{"retention":"off","used_bytes":0,"capacity_bytes":2147483648}}"#
        let service = try await Self.start(["journal.status": [offStatus]])
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()

        model.requestClear()

        #expect(model.pendingConfirmation == nil)
    }

    @Test("單獨關閉 hook：先等確認;確認後送 claude_hooks.remove,hook 顯示已關閉，日誌不動")
    func turnOffHookNeedsConfirmation() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()

        model.requestTurnOffHook()

        #expect(model.pendingConfirmation == .turnOffHook)
        #expect(service.messages(ofType: "claude_hooks.remove").isEmpty)

        await model.confirm()

        #expect(service.messages(ofType: "claude_hooks.remove").count == 1)
        #expect(model.hooks == ClaudeHooksState(isActive: false, claudeFound: true))
        #expect(service.messages(ofType: "journal.clear").isEmpty)
        #expect(service.messages(ofType: "journal.set_retention").isEmpty)
    }

    @Test("hook 沒裝：沒有可關閉的動作")
    func noHookToTurnOff() async throws {
        let inactive = #"{"type":"claude_hooks.status.result","hooks_active":false,"claude_found":true}"#
        let service = try await Self.start(["claude_hooks.status": [inactive]])
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()

        model.requestTurnOffHook()

        #expect(model.pendingConfirmation == nil)
    }

    @Test("唯讀裝置：讀得到狀態，但改期限、清除、關閉 hook 都不能動，也不送出")
    func readOnlyDeviceCannotChange() async throws {
        let service = try await Self.start(readOnly: true)
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()

        await model.chooseRetention(.days90)
        await model.chooseRetention(.off)
        model.requestClear()
        model.requestTurnOffHook()
        await model.confirm()

        #expect(model.isReadOnly)
        #expect(!model.canChange)
        #expect(model.pendingConfirmation == nil)
        guard case .loaded = model.content else { Issue.record("唯讀裝置也要讀得到狀態"); return }
        for type in ["journal.set_retention", "journal.clear", "claude_hooks.remove"] {
            #expect(service.messages(ofType: type).isEmpty, "\(type)")
        }
    }

    @Test("改設定失敗：保留原狀態、顯示說明")
    func actionFailureKeepsState() async throws {
        let failure = #"{"type":"error","code":"host_write_failed","message":"settings changed"}"#
        let service = try await Self.start(["claude_hooks.remove": [failure]])
        defer { Task { await service.stop() } }
        let model = Self.model(service)
        await model.refresh()
        model.requestTurnOffHook()

        await model.confirm()

        #expect(model.hooks?.isActive == true)
        #expect(model.actionError != nil)
        #expect(model.pendingConfirmation == nil)
    }

    @Test("日誌讀不到：顯示失敗")
    func statusFailure() async throws {
        let failure = #"{"type":"error","code":"internal_error","message":"boom"}"#
        let service = try await Self.start(["journal.status": [failure]])
        defer { Task { await service.stop() } }
        let model = Self.model(service)

        await model.refresh()

        guard case .failed = model.content else { Issue.record("應該失敗：\(model.content)"); return }
    }
}
