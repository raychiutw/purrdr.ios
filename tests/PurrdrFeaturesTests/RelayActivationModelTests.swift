import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
@testable import PurrdrFeatures
import Testing

/// 已存主機改用中繼模式(#1045):選了 → 一頁說明 → 一個主要按鈕 → 進度 → 完成;不能做的原因白話說明,沒有備援連線。
@MainActor
@Suite("中繼模式:啟用已存主機")
struct RelayActivationModelTests {
    final class Recorder {
        var enrolledNames: [String] = []
        var saved: [HostConfiguration] = []
        var discarded: [RelayAddress] = []
        var enrollErrors: [any Error] = []
        var saveError: (any Error)?
        var verifyError: (any Error)?
        var verified: [RelayAddress] = []
        var events: [String] = []
        var readOnly = false
    }

    struct SaveFailure: Error {}

    final class Box<Value>: @unchecked Sendable {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    @Test("失敗顯示走 ErrorLabel:操作記錄用的錯誤碼只有案例名")
    func problemRecordCodeIsTheCaseName() {
        #expect(RelayActivationProblem.somethingWentWrong.recordCode == "somethingWentWrong")
        #expect(RelayActivationProblem.hostNeedsUpdate.recordCode == "hostNeedsUpdate")
    }

    static let address = RelayAddress(keyHash: String(repeating: "ab", count: 32), hostPublicKey: String(repeating: "cd", count: 32))!

    static func model(
        host: HostConfiguration, availability: RelayActivationModel.Availability = .canActivate, available: Bool = true,
        recorder: Recorder = Recorder(), retrySleep: @escaping Sleep = { _ in }
    ) -> (model: RelayActivationModel, recorder: Recorder) {
        let model = RelayActivationModel(
            host: host, availability: availability, isAvailable: { available }, isReadOnly: { recorder.readOnly },
            enroll: { name in
                recorder.enrolledNames.append(name)
                if !recorder.enrollErrors.isEmpty { throw recorder.enrollErrors.removeFirst() }
                return Self.address
            },
            verify: { address in
                recorder.verified.append(address)
                recorder.events.append("verify")
                if let error = recorder.verifyError { throw error }
            },
            save: { updated in
                recorder.events.append("save")
                if let error = recorder.saveError { throw error }
                recorder.saved.append(updated)
            },
            discard: { address in recorder.discarded.append(address) }, retrySleep: retrySleep)
        return (model, recorder)
    }

    static func httpsHost() throws -> HostConfiguration {
        HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net")))
    }

    @Test("啟用:經那條連線登錄後,同一台主機(同 id、沿用裝置權杖)的連線方式換成中繼,名稱用編輯頁的")
    func activatesAndSwitchesConnection() async throws {
        let host = try Self.httpsHost()
        let (model, recorder) = Self.model(host: host)

        #expect(model.isOffered)
        #expect(model.canActivate)
        await model.activate(name: "  Studio  ")

        #expect(model.phase == .done)
        #expect(recorder.enrolledNames == ["Studio"])
        let saved = try #require(recorder.saved.first)
        #expect(saved.id == host.id)
        #expect(saved.name == "Studio")
        #expect(saved.connection == .relay(Self.address))
        #expect(model.activatedHost == saved)
        // 完成後不能再按(已經是中繼主機)。
        #expect(model.canActivate == false)
    }

    @Test("連線測試通過才存:先經中繼位址連線,再存")
    func verifiesBeforeSaving() async throws {
        let (model, recorder) = Self.model(host: try Self.httpsHost())

        await model.activate(name: "Mac")

        #expect(model.phase == .done)
        #expect(recorder.verified == [Self.address])
        #expect(recorder.events == ["verify", "save"])
    }

    @Test("中繼連不上:不存、撤掉剛登記的配對、原本連線設定不變,可重試")
    func unreachableRelayKeepsOriginalConnection() async throws {
        let recorder = Recorder()
        recorder.verifyError = HostServiceError.unreachable
        let host = try Self.httpsHost()
        let (model, _) = Self.model(host: host, recorder: recorder)

        await model.activate(name: "Mac")

        #expect(model.phase == .problem(.relayUnreachable))
        #expect(recorder.saved.isEmpty)
        #expect(recorder.discarded == [Self.address])
        #expect(model.activatedHost == nil)
        #expect(model.canActivate)
        // 重試:這次連得上就存下。
        recorder.verifyError = nil
        await model.activate(name: "Mac")
        #expect(model.phase == .done)
        #expect(recorder.saved.count == 1)
    }

    @Test("連線測試中被取消:撤銷配對在不受取消影響的情境執行,後台不留殘留配對(#1116)")
    func cancelDuringVerifyStillDiscardsOutsideTheCancelledTask() async throws {
        let recorder = Recorder()
        let discardSawCancellation = Box<Bool?>(nil)
        let verifying = Box(false)
        let model = RelayActivationModel(
            host: try Self.httpsHost(), availability: .canActivate, isAvailable: { true }, isReadOnly: { false },
            enroll: { _ in Self.address },
            verify: { _ in
                verifying.value = true
                // 等到被取消才丟錯(模擬 verify 的底層請求被取消)。
                try? await suspendUntilCancelled()
                throw CancellationError()
            },
            save: { recorder.saved.append($0) },
            discard: { address in
                // 若撤銷仍跑在已取消的 Task 裡,底層請求會立刻被取消、後台配對殘留。
                discardSawCancellation.value = Task.isCancelled
                recorder.discarded.append(address)
            })

        let running = Task { await model.activate(name: "Mac") }
        await pollWhile { !verifying.value }
        running.cancel()
        await running.value

        #expect(recorder.discarded == [Self.address])
        #expect(discardSawCancellation.value == false)
        #expect(recorder.saved.isEmpty)
        #expect(model.phase == .explaining)
    }

    /// 記錄重試間隔的計時器。
    final class RetrySleeps: Sendable {
        private let values = Mutex<[Duration]>([])
        var all: [Duration] { values.withLock { $0 } }
        func sleep(_ d: Duration) async throws { values.withLock { $0.append(d) } }
    }

    /// 實測時序(中繼 Worker 日誌):app 連入後約 300ms 內收到「主機不在線」,之後約 1 秒主機才連上中繼;
    /// 舊行為在第一次失敗就撤銷配對。以下第 1、2 次嘗試模擬這段空窗,第 3 次主機已上線。
    @Test("主機還沒連上中繼(app 連入後約 300ms 收到主機不在線、約 1 秒後主機才上線):間隔重試,第 N 次成功就啟用(#1195)")
    func retriesUntilHostComesOnline() async throws {
        let recorder = Recorder()
        let sleeps = RetrySleeps()
        let attempts = Box(0)
        let model = RelayActivationModel(
            host: try Self.httpsHost(), availability: .canActivate, isAvailable: { true }, isReadOnly: { false },
            enroll: { _ in Self.address },
            verify: { _ in
                attempts.value += 1
                if attempts.value < 3 { throw HostServiceError.unreachable }
            },
            save: { recorder.saved.append($0) },
            discard: { recorder.discarded.append($0) }, retrySleep: { try await sleeps.sleep($0) })

        await model.activate(name: "Mac")

        #expect(model.phase == .done)
        #expect(attempts.value == 3)
        #expect(sleeps.all == [.milliseconds(1500), .milliseconds(1500)])
        #expect(recorder.discarded.isEmpty)
        #expect(recorder.saved.count == 1)
    }

    @Test("一直不上線:等到總上限(20 秒)就停,撤銷配對、relayUnreachable(#1195)")
    func givesUpAfterTotalWait() async throws {
        let recorder = Recorder()
        recorder.verifyError = HostServiceError.unreachable
        let sleeps = RetrySleeps()
        let (model, _) = Self.model(host: try Self.httpsHost(), recorder: recorder, retrySleep: { try await sleeps.sleep($0) })

        await model.activate(name: "Mac")

        #expect(model.phase == .problem(.relayUnreachable))
        #expect(recorder.discarded == [Self.address])
        #expect(recorder.saved.isEmpty)
        let total = sleeps.all.reduce(Duration.zero, +)
        #expect(total <= .seconds(20))
        #expect(total > .seconds(18))
        #expect(recorder.verified.count == sleeps.all.count + 1)
    }

    @Test("確定性失敗第一次就停、不重試(#1195)")
    func deterministicFailuresDoNotRetry() async throws {
        let errors: [any Error] = [
            RelayConnectionError.deviceLimit, RelayConnectionError.quotaExhausted, RelayConnectionError.notEnabled,
            RelayConnectionError.pairingInvalid, RelayConnectionError.handshakeFailed, RelayConnectionError.unsupportedResumeVersion,
            HostServiceError.connectionLost,
        ]
        for error in errors {
            let recorder = Recorder()
            recorder.verifyError = error
            let sleeps = RetrySleeps()
            let (model, _) = Self.model(host: try Self.httpsHost(), recorder: recorder, retrySleep: { try await sleeps.sleep($0) })
            await model.activate(name: "Mac")
            #expect(model.phase == .problem(.relayUnreachable), "\(error)")
            #expect(recorder.verified.count == 1, "\(error)")
            #expect(sleeps.all.isEmpty, "\(error)")
            #expect(recorder.discarded == [Self.address], "\(error)")
        }
    }

    @Test("重試等待中被取消:立即停止,撤銷在不繼承取消的 Task 做完(#1195)")
    func cancelWhileWaitingToRetry() async throws {
        let recorder = Recorder()
        let waiting = Box(false)
        let discardSawCancellation = Box<Bool?>(nil)
        let model = RelayActivationModel(
            host: try Self.httpsHost(), availability: .canActivate, isAvailable: { true }, isReadOnly: { false },
            enroll: { _ in Self.address },
            verify: { _ in throw HostServiceError.unreachable },
            save: { recorder.saved.append($0) },
            discard: { address in
                discardSawCancellation.value = Task.isCancelled
                recorder.discarded.append(address)
            },
            retrySleep: { _ in
                waiting.value = true
                try await suspendUntilCancelled()
            })

        let running = Task { await model.activate(name: "Mac") }
        await pollWhile { !waiting.value }
        running.cancel()
        await running.value

        #expect(model.phase == .explaining)
        #expect(recorder.discarded == [Self.address])
        #expect(discardSawCancellation.value == false)
        #expect(recorder.saved.isEmpty)
    }

    @Test("重試規則:只有 unreachable 可重試;總等待不超過上限")
    func retryPolicyRules() {
        #expect(RelayVerifyRetryPolicy.isRetryable(HostServiceError.unreachable))
        #expect(!RelayVerifyRetryPolicy.isRetryable(HostServiceError.connectionLost))
        #expect(!RelayVerifyRetryPolicy.isRetryable(RelayConnectionError.deviceLimit))
        #expect(!RelayVerifyRetryPolicy.isRetryable(CancellationError()))
        let policy = RelayVerifyRetryPolicy()
        #expect(policy.allowsAnotherWait(after: .zero))
        #expect(!policy.allowsAnotherWait(after: .seconds(19)))
    }

    @Test("連線測試卡住:有自己的逾時,視為連不上:撤掉配對、不存、可重試(#1116)")
    func verifyHasItsOwnDeadline() async throws {
        let recorder = Recorder()
        let model = RelayActivationModel(
            host: try Self.httpsHost(), availability: .canActivate, isAvailable: { true }, isReadOnly: { false },
            enroll: { _ in Self.address },
            // 沒有期限時 verify 2 秒後會成功,測試以「失敗」而不是卡死呈現迴歸。
            verify: { _ in await pollWhile(limit: .seconds(2)) { true } },
            save: { recorder.saved.append($0) },
            discard: { recorder.discarded.append($0) },
            verifyDeadline: .seconds(1), sleep: { _ in })

        await model.activate(name: "Mac")

        #expect(model.phase == .problem(.relayUnreachable))
        #expect(recorder.discarded == [Self.address])
        #expect(recorder.saved.isEmpty)
        #expect(model.canActivate)
    }

    /// 虛擬時鐘:`advance` 讓過去的時間「流逝」,計時器睡到它走到期限才醒(不真的等)。
    final class VirtualClock: Sendable {
        private let elapsed = Mutex(Duration.zero)
        var now: Duration { elapsed.withLock { $0 } }
        private let checkCount = Mutex(0)
        /// 計時器看過時間的次數(`advance` 之後等它再看兩次,就知道期限計時器已經有機會醒來)。
        var checks: Int { checkCount.withLock { $0 } }
        func advance(_ amount: Duration) { elapsed.withLock { $0 += amount } }
        func sleep(_ deadline: Duration) async throws {
            await pollWhile {
                checkCount.withLock { $0 += 1 }
                return now < deadline
            }
        }
    }

    @Test("預設期限涵蓋中繼握手逾時:握手花 25 秒才成功的慢連線不被誤判連不上(#1116)")
    func slowButSuccessfulHandshakeIsNotMisjudged() async throws {
        #expect(RelayActivationModel.defaultVerifyDeadline > RelayHostServiceTransport.defaultHandshakeTimeout)
        let clock = VirtualClock()
        let recorder = Recorder()
        let model = RelayActivationModel(
            host: try Self.httpsHost(), availability: .canActivate, isAvailable: { true }, isReadOnly: { false },
            enroll: { _ in Self.address },
            verify: { _ in
                clock.advance(.seconds(25))
                // 給期限計時器機會醒來:期限比 25 秒短的話它會先贏(等它在新時間下至少檢查兩次,不靠固定時間)。
                let seen = clock.checks
                await pollWhile(limit: .seconds(2)) { clock.checks < seen + 2 }
            },
            save: { recorder.saved.append($0) },
            discard: { recorder.discarded.append($0) },
            sleep: { try await clock.sleep($0) })

        await model.activate(name: "Mac")

        #expect(model.phase == .done)
        #expect(recorder.discarded.isEmpty)
        #expect(recorder.saved.count == 1)
    }

    @Test("名稱欄空白:沿用原本的名稱")
    func blankNameKeepsOriginal() async throws {
        let (model, recorder) = Self.model(host: try Self.httpsHost())

        await model.activate(name: "   ")

        #expect(recorder.enrolledNames == ["Mac"])
        #expect(recorder.saved.first?.name == "Mac")
    }

    @Test("沒有裝置權杖(SSH 主機、沒配對過):不能直接啟用,不送任何請求,改走「用中繼配對」")
    func withoutDeviceTokenNeedsRelayPairing() async throws {
        let (model, recorder) = Self.model(host: try Self.httpsHost(), availability: .needsRelayPairing)

        #expect(model.canActivate == false)
        await model.activate(name: "Mac")

        #expect(model.phase == .explaining)
        #expect(recorder.enrolledNames.isEmpty)
        #expect(recorder.saved.isEmpty)
    }

    @Test("未登入或沒開通:不顯示、也不能啟用")
    func hiddenAndInertWhenUnavailable() async throws {
        let (model, recorder) = Self.model(host: try Self.httpsHost(), available: false)

        #expect(model.isOffered == false)
        await model.activate(name: "Mac")

        #expect(model.phase == .problem(.notEnabled))
        #expect(recorder.enrolledNames.isEmpty)
    }

    @Test("已經是中繼主機:不再提供啟用")
    func relayHostIsNotOffered() {
        let host = HostConfiguration(name: "Studio", connection: .relay(Self.address))
        let (model, _) = Self.model(host: host)

        #expect(model.isOffered == false)
    }

    @Test("唯讀裝置:說明這支裝置只能看,停用按鈕,不送請求")
    func readOnlyDeviceIsDisabledWithExplanation() async throws {
        let recorder = Recorder()
        recorder.readOnly = true
        let (model, _) = Self.model(host: try Self.httpsHost(), recorder: recorder)

        await model.prepare()
        #expect(model.phase == .problem(.readOnlyDevice))
        #expect(model.canActivate == false)
        await model.activate(name: "Mac")

        #expect(recorder.enrolledNames.isEmpty)
    }

    @Test("失敗:說明原因、不存任何東西;可重試的失敗再按一次就成功")
    func failureThenRetry() async throws {
        let recorder = Recorder()
        recorder.enrollErrors = [HostServiceError.unreachable]
        let (model, _) = Self.model(host: try Self.httpsHost(), recorder: recorder)

        await model.activate(name: "Mac")
        #expect(model.phase == .problem(.hostOffline))
        #expect(recorder.saved.isEmpty)
        #expect(model.canActivate)

        await model.activate(name: "Mac")
        #expect(model.phase == .done)
        #expect(recorder.saved.count == 1)
    }

    @Test("不能靠重試解決的失敗(要更新、要重新配對):停用按鈕")
    func nonRetryableFailureDisablesButton() async throws {
        let recorder = Recorder()
        recorder.enrollErrors = [RelayEnrollmentError.hostLacksRelay]
        let (model, _) = Self.model(host: try Self.httpsHost(), recorder: recorder)

        await model.activate(name: "Mac")

        #expect(model.phase == .problem(.hostNeedsUpdate))
        #expect(model.canActivate == false)
    }

    @Test("取消:回到說明頁,不顯示錯誤")
    func cancellationReturnsToExplaining() async throws {
        let recorder = Recorder()
        recorder.enrollErrors = [CancellationError()]
        let (model, _) = Self.model(host: try Self.httpsHost(), recorder: recorder)

        await model.activate(name: "Mac")

        #expect(model.phase == .explaining)
    }

    @Test("存不進這支裝置:撤銷剛登錄的配對,說明存檔失敗")
    func saveFailureDiscardsEnrollment() async throws {
        let recorder = Recorder()
        recorder.saveError = SaveFailure()
        let (model, _) = Self.model(host: try Self.httpsHost(), recorder: recorder)

        await model.activate(name: "Mac")

        #expect(model.phase == .problem(.saveFailed))
        #expect(recorder.discarded == [Self.address])
        #expect(model.activatedHost == nil)
    }

    @Test("各種錯誤對應到白話說明")
    func errorsMapToProblems() {
        let cases: [(any Error, RelayActivationProblem)] = [
            (RelayEnrollmentError.hostLacksRelay, .hostNeedsUpdate),
            (HostServiceError.hostServiceUpdateRequired(.relayMode, installedVersion: nil), .hostNeedsUpdate),
            (HostServiceError.unsupported("relay.install"), .hostNeedsUpdate),
            (HostServiceError.readOnlyDevice, .readOnlyDevice),
            (HostServiceError.notPaired, .hostNeedsPairing),
            (HostServiceError.deviceTokenInvalid, .hostNeedsPairing),
            (HostServiceError.unreachable, .hostOffline),
            (HostServiceError.connectionLost, .hostOffline),
            (BackendError.signedOut, .signedOut),
            (BackendError.backend(status: 403, code: "relay_not_enabled", message: ""), .notEnabled),
            (RelayConnectionError.notEnabled, .notEnabled),
            (BackendError.unreachable, .notReady),
            (RelayEndpointError.notProvisioned, .notReady),
            (SaveFailure(), .somethingWentWrong),
        ]
        for (error, expected) in cases {
            #expect(RelayActivationProblem(error: error) == expected, "\(error)")
        }
    }

    @Test("每種失敗都有標題與步驟,標題彼此不同")
    func everyProblemHasCopy() {
        let all: [RelayActivationProblem] = [
            .notEnabled, .signedOut, .readOnlyDevice, .hostNeedsUpdate, .hostNeedsPairing, .hostOffline, .notReady, .saveFailed,
            .somethingWentWrong,
        ]
        #expect(Set(all.map(\.headline)).count == all.count)
        for problem in all {
            #expect(!problem.headline.isEmpty)
            #expect(!problem.steps.isEmpty)
        }
    }
}
