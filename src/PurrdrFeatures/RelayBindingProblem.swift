import Foundation
import PurrdrCore

/// 中繼服務部署或刪除沒成功時要對使用者說的話:一則標題加一到兩步,不寫技術名詞。
public enum RelayBindingProblem: Equatable, Sendable {
    case tokenMissing
    case tokenRejected
    case tokenInactive
    case insufficientPermission
    case noAccount
    case unreachable
    /// Cloudflare 拒絕了部署(訊息只進記錄,不給使用者看)。
    case cloudflareRejected
    case saveFailed
    /// 這個版本的 app 沒有附上中繼程式。
    case unavailable
    /// 刪除 Cloudflare 上的 Worker 沒成功(清單與權杖都留著)。
    case workerDeleteFailed
    case somethingWentWrong

    /// 操作記錄用的錯誤碼(只有案例名)。
    var recordCode: String { String(describing: self) }

    public var headline: String {
        switch self {
        case .tokenMissing: String(localized: "Paste your Cloudflare token first")
        case .tokenRejected: String(localized: "Cloudflare didn’t accept this token")
        case .tokenInactive: String(localized: "This token has expired or been turned off")
        case .insufficientPermission: String(localized: "This token can’t set up the relay")
        case .noAccount: String(localized: "This token can’t see a Cloudflare account")
        case .unreachable: String(localized: "Couldn’t reach Cloudflare")
        case .cloudflareRejected: String(localized: "Cloudflare couldn’t set up the relay")
        case .saveFailed: String(localized: "Couldn’t save the token on this device")
        case .unavailable: String(localized: "This version of Purrdr can’t set up the relay")
        case .workerDeleteFailed: String(localized: "Couldn’t remove the relay from Cloudflare")
        case .somethingWentWrong: String(localized: "Something went wrong")
        }
    }

    public var steps: [String] {
        switch self {
        case .tokenMissing:
            [String(localized: "Tap Create Token, then paste the token here.")]
        case .tokenRejected, .tokenInactive:
            [String(localized: "Tap Create Token to make a new one, then paste it here.")]
        case .insufficientPermission:
            [String(localized: "Tap Create Token: the permissions are already filled in."), String(localized: "Paste the new token here.")]
        case .noAccount:
            [String(localized: "Tap Create Token: the permissions are already filled in."), String(localized: "Paste the new token here.")]
        case .unreachable:
            [String(localized: "Check your internet connection, then try again.")]
        case .cloudflareRejected, .somethingWentWrong:
            [String(localized: "Try again."), String(localized: "If it keeps failing, update Purrdr.")]
        case .saveFailed:
            [String(localized: "Try again.")]
        case .unavailable:
            [String(localized: "Update Purrdr from the App Store, then try again.")]
        case .workerDeleteFailed:
            [String(localized: "Check your internet connection and that the token still works, then try again.")]
        }
    }

    /// 再按一次有機會成功。
    public var canRetry: Bool {
        switch self {
        case .tokenMissing, .tokenRejected, .tokenInactive, .insufficientPermission, .noAccount, .unavailable: false
        case .unreachable, .cloudflareRejected, .saveFailed, .workerDeleteFailed, .somethingWentWrong: true
        }
    }
}

extension RelayBindingProblem {
    /// 部署時 Cloudflare 端的失敗(要使用者選帳號的由 model 另外處理)。
    init(deployError: RelayDeploymentError) {
        switch deployError {
        case .tokenRejected: self = .tokenRejected
        case .tokenInactive: self = .tokenInactive
        case .insufficientPermission: self = .insufficientPermission
        case .noAccount: self = .noAccount
        case .unreachable: self = .unreachable
        case .cloudflare: self = .cloudflareRejected
        case .invalidResponse, .multipleAccounts, .versionUnknown: self = .somethingWentWrong
        }
    }

    /// 刪 Worker 時丟出的錯誤:連不上單獨說明,其他都是刪除沒成功。
    init(deleteError error: any Error) {
        if let deployError = error as? RelayDeploymentError {
            self = deployError == .unreachable ? .unreachable : .workerDeleteFailed
        } else {
            self = .somethingWentWrong
        }
    }
}
