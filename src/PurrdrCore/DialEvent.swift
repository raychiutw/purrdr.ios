import Foundation

/// 連線層送出的撥號事件(spec #1494、#1496):備援要的是「這組連線方式能不能連上」,
/// 由真正撥號的地方(`HTTPSHostConnection.open()`,HTTPS、SSH 橋接、中繼共用)直接說,不從讀取結果反推。
///
/// 不變式:
/// - 每次撥號恰好一個結果(`connected` 或 `dialFailed`),期間最多一個 `dialStalled`;
/// - `dropped` 只跟在 `connected` 之後,app 自己關閉不算;
/// - 退避擋下、已退休、沒權杖、權杖被拒這些「沒有真的撥號」的呼叫不送任何事件;
/// - 中繼在 session 內部接回成功不送事件;
/// - 取消的嘗試(`disconnect`、`retire`)沒有結果事件,下一次撥號視同新的嘗試(已送出的 `dialStalled` 不會被收回)。
public enum DialEvent: Sendable, Equatable {
    /// 收到主機服務 welcome 且主機身分通過。
    case connected
    /// 真的撥了、失敗(撥號錯、welcome 逾時、握手錯)。
    case dialFailed(DialFailure)
    /// 同一次撥號進行超過門檻(15 秒)。
    case dialStalled
    /// 連上過的 session 結束(app 自己關閉不算)。`connected` 之後到結束觀察者登記之間才結束的也照送。
    case dropped
}

/// 撥號失敗的種類(在錯誤發生處分類,`HostServiceError` 不動)。
public enum DialFailure: Sendable, Equatable {
    /// 連不上:網路、撥號、welcome 逾時、握手失敗。
    case unreachable
    /// 主機身分和已記下的不一樣(或沒出示、簽章不合)。
    case identityMismatch
    /// 這組沒配對、權杖無效或已撤銷:要重新配對才能再連。
    case needsPairing
    /// 要使用者處理才能繼續(確認指紋、等核准、更新 app 或主機服務…):不是這組連不上,不計次、不換組。
    case actionRequired
    /// 中繼裝置已滿,`retryAfter` 之後才值得再試。
    case relayLimit(retryAfter: Duration)

    /// 錯誤 → 撥號失敗種類。與備援現有的分類一致(`FailoverClassifier` 回 `nil` 的都是 `.actionRequired`)。
    public static func classify(_ error: any Error) -> DialFailure {
        switch error {
        case let error as HostServiceError:
            switch error {
            case .hostIdentityChanged, .hostIdentityMissing, .hostIdentityInvalid: return .identityMismatch
            case .notPaired, .deviceTokenInvalid, .deviceTokenRevoked: return .needsPairing
            case .devicePendingApproval, .pairingCodeInvalid, .pairingCodeExpired, .protocolVersionUnsupported, .hostServiceUpdateRequired,
                .herdrUnavailable, .herdrCapabilityMissing, .readOnlyDevice, .unsupported, .paneChanged, .queueFull, .queueItemUnknown,
                .agentArgumentNotAllowed, .bypassPermissionsDisabled:
                return .actionRequired
            default: return .unreachable
            }
        case let error as RelayConnectionError:
            if error.isLimit { return .relayLimit(retryAfter: .seconds(error.retryDelay)) }
            return error.requiresAppUpdate ? .actionRequired : .unreachable
        case let error as SSHConnectionError:
            switch error {
            case .hostKeyChanged: return .identityMismatch
            case .hostKeyUnverified, .tailscaleCheckCancelled: return .actionRequired
            default: return .unreachable
            }
        case is HerdrError:
            return .actionRequired
        default:
            return .unreachable
        }
    }
}
