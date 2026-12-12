import Foundation
import PurrdrCore

/// 首次綁定沒成功時要對使用者說的話:一則標題加一到兩步,不寫技術名詞。
public enum RelayBindingProblem: Equatable, Sendable {
    case tokenMissing
    case tokenRejected
    case tokenInactive
    case insufficientPermission
    case noAccount
    case unreachable
    /// Cloudflare 拒絕了部署(訊息只進記錄,不給使用者看)。
    case cloudflareRejected
    /// 中繼已部署,但記到 Purrdr 帳號失敗。
    case reportFailed
    case signedOut
    case saveFailed
    /// 這個版本的 app 沒有附上中繼程式。
    case unavailable
    case deviceNotReady
    /// 刪除 Cloudflare 上的 Worker 沒成功(解綁沒有進行)。
    case workerDeleteFailed
    /// Purrdr 帳號那邊解綁沒成功。
    case unbindFailed
    /// 讀不到 Purrdr 帳號記的中繼綁定,不能判斷是首次綁定還是換帳號,所以不部署。
    case bindingUnavailable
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
        case .reportFailed: String(localized: "The relay is set up, but Purrdr couldn’t save it")
        case .signedOut: String(localized: "Sign in to Purrdr first")
        case .saveFailed: String(localized: "Couldn’t save the token on this device")
        case .unavailable: String(localized: "This version of Purrdr can’t set up the relay")
        case .deviceNotReady: String(localized: "This device isn’t ready yet")
        case .workerDeleteFailed: String(localized: "Couldn’t remove the relay from Cloudflare")
        case .unbindFailed: String(localized: "Couldn’t stop using this relay")
        case .bindingUnavailable: String(localized: "Couldn’t check the relay status")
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
        case .reportFailed:
            [String(localized: "Check your internet connection, then try again.")]
        case .signedOut:
            [String(localized: "Sign in to your account, then try again.")]
        case .saveFailed:
            [String(localized: "Try again.")]
        case .unavailable:
            [String(localized: "Update Purrdr from the App Store, then try again.")]
        case .deviceNotReady:
            [String(localized: "Unlock this device, then try again.")]
        case .workerDeleteFailed:
            [String(localized: "Try again, or turn off “Also remove the relay from Cloudflare” and stop using it anyway.")]
        case .unbindFailed, .bindingUnavailable:
            [String(localized: "Check your internet connection, then try again.")]
        }
    }

    /// 再按一次有機會成功。
    public var canRetry: Bool {
        switch self {
        case .tokenMissing, .tokenRejected, .tokenInactive, .insufficientPermission, .noAccount, .signedOut, .unavailable: false
        case .unreachable, .cloudflareRejected, .reportFailed, .saveFailed, .deviceNotReady, .workerDeleteFailed, .unbindFailed, .bindingUnavailable, .somethingWentWrong: true
        }
    }
}

extension RelayBindingProblem {
    /// 部署時 Cloudflare 端的失敗(要使用者選帳號或確認換帳號的由 model 另外處理)。
    init(deployError: RelayDeploymentError) {
        switch deployError {
        case .tokenRejected: self = .tokenRejected
        case .tokenInactive: self = .tokenInactive
        case .insufficientPermission: self = .insufficientPermission
        case .noAccount: self = .noAccount
        case .unreachable: self = .unreachable
        case .cloudflare: self = .cloudflareRejected
        case .invalidResponse, .multipleAccounts, .accountChanged, .versionUnknown: self = .somethingWentWrong
        }
    }

    /// 部署之後回報後台時丟出的錯誤(`BackendError`)。
    init(reportError error: any Error) {
        if case BackendError.signedOut = error {
            self = .signedOut
        } else {
            self = error is BackendError ? .reportFailed : .somethingWentWrong
        }
    }

    /// 解綁時丟出的錯誤:刪 Worker 的 Cloudflare 錯誤,或通知後台解綁的 `BackendError`。
    init(unbindError error: any Error) {
        if let deployError = error as? RelayDeploymentError {
            self = deployError == .unreachable ? .unreachable : .workerDeleteFailed
        } else if case BackendError.signedOut = error {
            self = .signedOut
        } else {
            self = error is BackendError ? .unbindFailed : .somethingWentWrong
        }
    }
}
