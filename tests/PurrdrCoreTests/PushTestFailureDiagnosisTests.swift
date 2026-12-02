import Foundation
import PurrdrCore
@testable import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 測試通知失敗的底層原因(#815):每種失敗都分得出來源,且不含配對密鑰與完整裝置 id。
@Suite("測試通知失敗的診斷原因")
struct PushTestFailureDiagnosisTests {
    static let deviceID = PushDeviceID(rawValue: "0123456789abcdef")!
    static let pairingKey = String(repeating: "ab", count: 32)

    /// 讓 SSH 通知器對假主機跑一次,回傳它丟出的錯誤。
    static func sendFailure(_ reply: FakeReply) async -> (any Error)? {
        let host = FakeHost()
        let command = HostFileScript.command(
            SSHPushTestNotifier.script, arguments: ["push-\(deviceID.rawValue)", SSHPushTestNotifier.jsonStringContent("Studio")])
        await host.expect(command, reply: reply)
        do {
            try await SSHPushTestNotifier(channel: host, deviceID: deviceID, hostName: "Studio").send()
            return nil
        } catch {
            return error
        }
    }

    @Test("script 非預期的 exit code:帶出 exit code 與 stderr")
    func unexpectedExitCodeKeepsExitCodeAndStderr() async {
        let error = await Self.sendFailure(FakeReply(stderr: Data("sed: boom".utf8), exitCode: 5))
        #expect(error as? PushTestNotificationError == .scriptFailed(exitCode: 5, stderr: "sed: boom"))
    }

    @Test("exit 0 但輸出不是數字:標成輸出異常,帶出原文")
    func nonNumericOutputIsUnexpectedOutput() async {
        let error = await Self.sendFailure(FakeReply(stdout: Data("oops\n".utf8)))
        #expect(error as? PushTestNotificationError == .unexpectedOutput("oops"))
    }

    @Test("script 非預期 exit code:reason 與 exit code,stderr 在 detail")
    func scriptExitCode() {
        let diagnosis = PushTestFailureDiagnosis(
            error: PushTestNotificationError.scriptFailed(exitCode: 5, stderr: "sed: boom"), elapsed: .seconds(1))
        #expect(diagnosis == PushTestFailureDiagnosis(reason: "script_exit", value: 5, detail: "sed: boom"))
    }

    @Test("app 端期限逾時:reason 是 deadline_exceeded,value 是實際耗時秒數")
    func deadline() {
        let diagnosis = PushTestFailureDiagnosis(error: HostCommandError.deadlineExceeded, elapsed: .milliseconds(20_400))
        #expect(diagnosis == PushTestFailureDiagnosis(reason: "deadline_exceeded", value: 20))
    }

    @Test("後台回非預期狀態碼:reason 是 http_status,value 是狀態碼")
    func backendRejected() {
        let diagnosis = PushTestFailureDiagnosis(error: PushTestNotificationError.backendRejected(statusCode: 500), elapsed: .seconds(1))
        #expect(diagnosis == PushTestFailureDiagnosis(reason: "http_status", value: 500))
    }

    @Test("exit 0 但輸出不是數字:reason 是 non_numeric_output")
    func nonNumericOutput() {
        let diagnosis = PushTestFailureDiagnosis(error: PushTestNotificationError.unexpectedOutput("oops"), elapsed: .seconds(1))
        #expect(diagnosis == PushTestFailureDiagnosis(reason: "non_numeric_output", detail: "oops"))
    }

    @Test("SSH 通道錯誤:reason 帶錯誤型別與種類(不含關聯值)")
    func channelError() {
        enum ChannelFailure: Error { case connectionReset(String) }
        let diagnosis = PushTestFailureDiagnosis(error: ChannelFailure.connectionReset("10.0.0.5"), elapsed: .seconds(1))
        #expect(diagnosis.reason == "channel_error.ChannelFailure.connectionReset")
        #expect(diagnosis.value == nil)
    }

    @Test("其他已知的失敗各有自己的 reason", arguments: [
        (PushTestNotificationError.notPaired, "not_paired"), (.curlMissing, "curl_missing"),
        (.backendUnreachable("curl: (6)"), "backend_unreachable"), (.subscriptionRequired, "subscription_required"),
        (.dailyLimitReached, "daily_limit_reached"), (.rateLimited, "rate_limited"), (.apnsFailed, "apns_failed"),
    ])
    func knownFailureReasons(error: PushTestNotificationError, reason: String) {
        #expect(PushTestFailureDiagnosis(error: error, elapsed: .seconds(1)).reason == reason)
    }

    @Test("detail 遮掉 16 位以上的十六進位(配對密鑰、完整裝置 id)")
    func detailRedactsHexIdentifiers() {
        let stderr = "key=\(Self.pairingKey) device=\(Self.deviceID.rawValue) exit"
        let diagnosis = PushTestFailureDiagnosis(error: PushTestNotificationError.scriptFailed(exitCode: 1, stderr: stderr), elapsed: .zero)
        #expect(diagnosis.detail == "key=<redacted> device=<redacted> exit")
    }
}
