import Foundation

/// 測試通知失敗的底層原因(#815):`reason` 與 `value` 是固定代碼與數值(可進診斷檔),`detail` 只給 Console(且遮掉長十六進位)。
public struct PushTestFailureDiagnosis: Equatable, Sendable {
    public var reason: String
    /// exit code、HTTP 狀態碼或耗時秒數。
    public var value: Int?
    public var detail: String?

    public init(reason: String, value: Int? = nil, detail: String? = nil) {
        self.reason = reason
        self.value = value
        self.detail = detail
    }

    public init(error: any Error, elapsed: Duration) {
        if let failure = error as? PushTestNotificationError {
            self = Self.diagnosis(for: failure)
        } else if let command = error as? HostCommandError, command == .deadlineExceeded {
            self.init(reason: "deadline_exceeded", value: Int(elapsed.components.seconds))
        } else {
            self.init(reason: "channel_error.\(Self.kind(of: error))", detail: Self.redacted(String(describing: error)))
        }
    }

    private static func diagnosis(for failure: PushTestNotificationError) -> PushTestFailureDiagnosis {
        switch failure {
        case .notPaired: PushTestFailureDiagnosis(reason: "not_paired")
        case .subscriptionRequired: PushTestFailureDiagnosis(reason: "subscription_required")
        case .dailyLimitReached: PushTestFailureDiagnosis(reason: "daily_limit_reached")
        case .rateLimited: PushTestFailureDiagnosis(reason: "rate_limited")
        case .apnsFailed: PushTestFailureDiagnosis(reason: "apns_failed")
        case .curlMissing: PushTestFailureDiagnosis(reason: "curl_missing")
        case .backendUnreachable(let message): PushTestFailureDiagnosis(reason: "backend_unreachable", detail: redacted(message))
        case .backendRejected(let statusCode): PushTestFailureDiagnosis(reason: "http_status", value: statusCode)
        case .scriptFailed(let exitCode, let stderr): PushTestFailureDiagnosis(reason: "script_exit", value: exitCode, detail: redacted(stderr))
        case .unexpectedOutput(let output): PushTestFailureDiagnosis(reason: "non_numeric_output", detail: redacted(output))
        case .failed(let message): PushTestFailureDiagnosis(reason: "failed", detail: redacted(message))
        }
    }

    /// `型別.種類`(列舉的 case 名稱,不含關聯值)。
    private static func kind(of error: any Error) -> String {
        let typeName = String(describing: type(of: error))
        let caseName = Mirror(reflecting: error).children.first?.label
            ?? String(String(describing: error).prefix { $0 != "(" }).nilIfNotIdentifier
        return caseName.map { "\(typeName).\($0)" } ?? typeName
    }

    /// 16 個以上的十六進位字元(配對密鑰、完整裝置 id)換成 `<redacted>`,長度上限 200。
    static func redacted(_ text: String) -> String {
        let masked = text.replacingOccurrences(of: "[0-9a-fA-F]{16,}", with: "<redacted>", options: .regularExpression)
        return String(masked.prefix(200))
    }
}

private extension String {
    var nilIfNotIdentifier: String? { isEmpty || contains(" ") ? nil : self }
}
