import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// HTTPS 與中繼主機代為更新 herdr(#1733)。
@MainActor
@Suite("herdr 代為更新")
struct HerdrRemoteUpdateModelTests {
    nonisolated static func check(
        _ method: HerdrUpdateMethod = .byPurrdr, installed: String? = "0.9.3", running: String? = "0.9.3",
        latest: String? = "0.9.6", available: Bool? = true, command: String? = nil
    ) -> HerdrUpdateCheck {
        .init(
            installedVersion: installed, runningVersion: running, latestVersion: latest, updateAvailable: available,
            method: method, command: command)
    }

    static func situation(_ model: HerdrRemoteUpdateModel) throws -> HerdrUpdateSituation {
        guard case .loaded(let situation) = model.status else { throw Mismatch(status: model.status) }
        return situation
    }

    struct Mismatch: Error { let status: HerdrRemoteUpdateModel.Status }

    struct ActionCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var check = HerdrRemoteUpdateModelTests.check()
        var progress = HerdrUpdateProgress(.idle)
        var readOnly = false
        let expected: HerdrUpdateSituation.Action
    }

    @Test("能做什麼由主機回報決定", arguments: [
        ActionCase(testDescription: "可代為更新", expected: .update(isRetry: false)),
        ActionCase(testDescription: "查不到最新版本仍可更新", check: check(latest: nil, available: nil), expected: .update(isRetry: false)),
        ActionCase(testDescription: "已是最新", check: check(installed: "0.9.6", running: "0.9.6", available: false), expected: .none),
        ActionCase(testDescription: "唯讀裝置", readOnly: true, expected: .none),
        ActionCase(testDescription: "更新中", progress: .init(.updating), expected: .none),
        ActionCase(testDescription: "做完了", progress: .init(.done), expected: .none),
        ActionCase(
            testDescription: "做完了,版本還沒重查", progress: .init(.done, fromVersion: "0.9.3", toVersion: "0.9.6"), expected: .none),
        ActionCase(
            testDescription: "做完之後又出了新版", check: check(installed: "0.9.6", latest: "0.9.7"),
            progress: .init(.done, fromVersion: "0.9.3", toVersion: "0.9.6"), expected: .update(isRetry: false)),
        ActionCase(
            testDescription: "套件管理工具", check: check(.homebrew, command: "brew upgrade herdr"),
            expected: .manual(.homebrew, command: "brew upgrade herdr")),
        ActionCase(
            testDescription: "要先結束 herdr", check: check(.sessionsMustStop, command: "herdr update"),
            expected: .manual(.sessionsMustStop, command: "herdr update")),
        ActionCase(testDescription: "主機沒給指令就沒有指令", check: check(.unknown), expected: .manual(.unknown, command: nil)),
        ActionCase(
            testDescription: "下載失敗可再試", progress: .init(.failed(.network, detail: nil, command: nil)), expected: .update(isRetry: true)),
        ActionCase(
            testDescription: "寫不進去:主機給指令",
            progress: .init(.failed(.permission, detail: nil, command: "sudo herdr update")),
            expected: .manual(.needsPermission, command: "sudo herdr update")),
        ActionCase(
            testDescription: "要先結束(失敗才知道)",
            progress: .init(.failed(.sessionsMustStop, detail: nil, command: "herdr update")),
            expected: .manual(.sessionsMustStop, command: "herdr update")),
    ])
    func actions(_ testCase: ActionCase) async throws {
        let host = FakeHerdrUpdateHost(readOnly: testCase.readOnly, check: testCase.check, status: testCase.progress)
        let model = HerdrRemoteUpdateModel(host: host)

        await model.refresh()

        #expect(try Self.situation(model).action == testCase.expected)
    }

    @Test("執行中的比磁碟上的舊:要重新啟動", arguments: [("0.9.6", "0.9.3", true), ("0.9.6", "0.9.6", false), ("0.9.6", nil, false)] as [(String, String?, Bool)])
    func needsRestart(installed: String, running: String?, expected: Bool) async throws {
        let host = FakeHerdrUpdateHost(check: Self.check(installed: installed, running: running, available: false))
        let model = HerdrRemoteUpdateModel(host: host)

        await model.refresh()

        #expect(try Self.situation(model).needsRestart == expected)
    }

    @Test("主機沒有這項能力:不查、不送")
    func unsupported() async {
        let host = FakeHerdrUpdateHost(advertised: false)
        let model = HerdrRemoteUpdateModel(host: host)

        await model.refresh()
        await model.update()

        #expect(model.status == .unsupported)
        #expect(await host.calls.isEmpty)
    }

    @Test("連上之後才知道沒有這項能力:一樣是不支援")
    func unsupportedWhenCheckSaysSo() async {
        let host = FakeHerdrUpdateHost(advertised: nil)
        await host.setChecks([.failure(HostServiceError.hostServiceUpdateRequired(.herdrUpdate, installedVersion: nil))])
        let model = HerdrRemoteUpdateModel(host: host)

        await model.refresh()

        #expect(model.status == .unsupported)
    }

    @Test("一次都讀不到:有說明,不猜")
    func unreadable() async {
        let host = FakeHerdrUpdateHost(advertised: nil)
        await host.setChecks([.failure(HostServiceError.hostNotFound)])
        let model = HerdrRemoteUpdateModel(host: host)

        await model.refresh()

        #expect(model.status == .unreadable)
        #expect(model.error != nil)
    }

    @Test("更新:看得到進度,輪詢到完成後重查版本並通知")
    func updateToDone() async throws {
        let host = FakeHerdrUpdateHost()
        let sleeper = RecordingSleeper(fires: { _ in true })
        let model = HerdrRemoteUpdateModel(host: host, sleep: sleeper.sleep)
        var updated = 0
        model.onUpdated = { updated += 1 }
        await model.refresh()

        await model.update()
        #expect(try Self.situation(model).progress.phase == .updating)
        #expect(model.requestCount == 1)

        await host.setStatuses([
            .success(.init(.updating)), .success(.init(.updating)), .success(.init(.done, fromVersion: "0.9.3", toVersion: "0.9.6")),
        ])
        await host.setChecks([.success(Self.check(installed: "0.9.6", running: "0.9.3", available: false))])
        await model.run()

        let situation = try Self.situation(model)
        #expect(situation.progress.phase == .done)
        #expect(situation.needsRestart)
        #expect(situation.action == .none)
        #expect(updated == 1)
        #expect(await sleeper.requested == [HerdrRemoteUpdateModel.workingInterval, HerdrRemoteUpdateModel.workingInterval])
        #expect(await host.startCount == 1)
    }

    @Test("沒收到回覆:重讀進度確認,不再要求一次")
    func lostReplyThenDone() async throws {
        let host = FakeHerdrUpdateHost()
        await host.setStarts([.failure(HostServiceError.hostNotFound)])
        let model = HerdrRemoteUpdateModel(host: host)
        await model.refresh()
        await host.setStatuses([.success(.init(.done, fromVersion: "0.9.3", toVersion: "0.9.6"))])
        await host.setChecks([.success(Self.check(installed: "0.9.6", available: false))])

        await model.update()

        let situation = try Self.situation(model)
        #expect(situation.progress.phase == .done)
        #expect(!situation.isUnconfirmed)
        #expect(await host.startCount == 1)
    }

    @Test("沒收到回覆、主機服務重啟過(idle):以版本判斷", arguments: [("0.9.6", true), ("0.9.3", false)])
    func lostReplyThenIdle(installed: String, didUpdate: Bool) async throws {
        let host = FakeHerdrUpdateHost()
        await host.setStarts([.failure(HostServiceError.hostNotFound)])
        let model = HerdrRemoteUpdateModel(host: host)
        await model.refresh()
        await host.setChecks([.success(Self.check(installed: installed))])

        await model.update()

        let situation = try Self.situation(model)
        #expect(!situation.isUnconfirmed)
        #expect(situation.couldNotConfirm == !didUpdate)
        #expect((situation.progress.phase == .done) == didUpdate)
        #expect(await host.startCount == 1)
    }

    @Test("沒收到回覆又讀不到:維持「確認中」,輪詢到讀得到為止")
    func lostReplyStaysUnconfirmed() async throws {
        let host = FakeHerdrUpdateHost()
        await host.setStarts([.failure(HostServiceError.hostNotFound)])
        let sleeper = RecordingSleeper(fires: { _ in true })
        let model = HerdrRemoteUpdateModel(host: host, sleep: sleeper.sleep)
        await model.refresh()
        await host.setStatuses([.failure(HostServiceError.hostNotFound)])

        await model.update()
        #expect(try Self.situation(model).isUnconfirmed)
        #expect(try Self.situation(model).action == .none)
        #expect(model.error != nil)

        await host.setStatuses([.failure(HostServiceError.hostNotFound), .success(.init(.done))])
        await model.run()

        #expect(try Self.situation(model).progress.phase == .done)
        #expect(model.error == nil)
        #expect(await host.startCount == 1)
    }

    @Test("只在回應裡說的失敗,之後讀到 idle 不蓋掉")
    func rejectionSurvivesIdle() async throws {
        let failed = HerdrUpdateProgress(.failed(.packageManager, detail: nil, command: "brew upgrade herdr"))
        let host = FakeHerdrUpdateHost(start: failed)
        let model = HerdrRemoteUpdateModel(host: host)
        await model.refresh()

        await model.update()
        await model.refresh()

        #expect(try Self.situation(model).progress == failed)
    }

    @Test("送出時才發現是唯讀裝置:改成唯讀,不當成沒收到回覆")
    func readOnlyRejected() async throws {
        let host = FakeHerdrUpdateHost()
        await host.setStarts([.failure(HostServiceError.readOnlyDevice)])
        let model = HerdrRemoteUpdateModel(host: host)
        await model.refresh()

        await model.update()

        let situation = try Self.situation(model)
        #expect(situation.isReadOnly)
        #expect(!situation.isUnconfirmed)
        #expect(situation.action == .none)
    }

    @Test("看不懂的方式記診斷")
    func unknownIsReported() async {
        let host = FakeHerdrUpdateHost(check: Self.check(.unrecognized))
        var reported: [Set<InterpretationKind>] = []
        let model = HerdrRemoteUpdateModel(host: host, reportUnknown: { reported.append($0) })

        await model.refresh()

        #expect(reported == [[.herdrUpdate]])
    }
}
