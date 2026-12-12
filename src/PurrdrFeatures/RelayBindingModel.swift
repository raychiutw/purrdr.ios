import Foundation
import Observation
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
        }
    }

    /// 再按一次有機會成功。
    public var canRetry: Bool {
        switch self {
        case .tokenMissing, .tokenRejected, .tokenInactive, .insufficientPermission, .noAccount, .signedOut, .unavailable: false
        case .unreachable, .cloudflareRejected, .reportFailed, .saveFailed, .deviceNotReady, .somethingWentWrong: true
        }
    }
}

/// 帳號頁的中繼區塊(purrdr.ios#1311、purrdr.server#ADR-0021):貼上 Cloudflare API 權杖 → 部署中繼到會員自己的帳號 → 回報後台。
///
/// 權杖只存這支裝置的 Keychain、**依會員區分**:`load(for:)` 換了會員就清掉畫面狀態並重讀,部署只用目前會員的權杖。
/// 沒有權杖的裝置也看得到後台記的中繼版本、權杖到期日與上次更新的裝置。
@MainActor
@Observable
public final class RelayBindingModel {
    public enum Phase: Equatable, Sendable {
        case idle
        case deploying(RelayDeployStep)
        /// 權杖看得到多個帳號,等使用者選(選好呼叫 `deploy(accountID:)`)。
        case chooseAccount([CloudflareAccount])
        case done(RelayDeployment.Outcome)
        case problem(RelayBindingProblem)
    }

    public private(set) var memberID: String?
    public private(set) var binding: RelayBinding?
    public private(set) var hasLoaded = false
    public private(set) var loadFailed = false
    public private(set) var hasStoredToken = false
    /// 上次更新中繼的裝置名稱(認不得時 `nil`)。
    public private(set) var updatedDeviceName: String?
    public private(set) var phase: Phase = .idle
    public var tokenInput = ""

    private let backend: any RelayBindingBackend
    private let tokens: any RelayTokenStore
    private let transport: any RelayDeployTransport
    private let artifact: RelayArtifact?
    private let backendURL: String
    private let deviceID: @MainActor () -> String?
    private let deviceName: @Sendable (String) async -> String?

    /// - Parameter backendURL: 中繼抓憑證公鑰用的後台網址(結尾的 `/` 會去掉)。
    /// - Parameter deviceID: 這支裝置的後台裝置 id(推播裝置 id);讀不到時是 `nil`。
    /// - Parameter deviceName: 把後台的裝置 id 換成名稱(認不得是 `nil`)。
    public init(
        backend: any RelayBindingBackend, tokens: any RelayTokenStore, transport: any RelayDeployTransport, artifact: RelayArtifact?,
        backendURL: String, deviceID: @escaping @MainActor () -> String?, deviceName: @escaping @Sendable (String) async -> String? = { _ in nil }
    ) {
        self.backend = backend
        self.tokens = tokens
        self.transport = transport
        self.artifact = artifact
        self.backendURL = backendURL.hasSuffix("/") ? String(backendURL.dropLast()) : backendURL
        self.deviceID = deviceID
        self.deviceName = deviceName
    }

    public var isDeploying: Bool {
        if case .deploying = phase { return true }
        return false
    }

    /// 有目前會員、不在部署中,而且有輸入或已存的權杖。
    public var canDeploy: Bool {
        memberID != nil && !isDeploying && (!trimmedInput.isEmpty || hasStoredToken)
    }

    private var trimmedInput: String { tokenInput.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 進帳號頁、下拉重新整理與會員改變時呼叫:換了會員(含登出)先清掉畫面狀態,再讀後台的綁定。
    public func load(for member: Member?) async {
        if member?.id != memberID {
            memberID = member?.id
            binding = nil
            hasLoaded = false
            loadFailed = false
            updatedDeviceName = nil
            phase = .idle
            tokenInput = ""
        }
        guard let memberID else {
            hasStoredToken = false
            return
        }
        hasStoredToken = ((try? tokens.token(memberID: memberID)) ?? nil) != nil
        await reloadBinding(for: memberID)
    }

    /// - Parameter accountID: 權杖看得到多個帳號時使用者選的帳號。
    public func deploy(accountID: String? = nil) async {
        guard let memberID, !isDeploying else { return }
        guard let artifact else {
            phase = .problem(.unavailable)
            return
        }
        guard let deviceID = deviceID() else {
            phase = .problem(.deviceNotReady)
            return
        }
        guard let token = currentToken(memberID: memberID) else {
            phase = .problem(.tokenMissing)
            return
        }
        phase = .deploying(.checkingToken)
        let deployer = RelayDeployer(transport: transport, backend: backend, artifact: artifact, backendURL: backendURL, deviceID: deviceID)
        do {
            let deployment = try await deployer.deploy(token: token, accountID: accountID) { [weak self] step in
                Task { @MainActor in self?.advance(to: step) }
            }
            guard self.memberID == memberID else { return }
            do {
                try tokens.setToken(token, memberID: memberID)
            } catch {
                phase = .problem(.saveFailed)
                return
            }
            hasStoredToken = true
            tokenInput = ""
            phase = .done(deployment.outcome)
            await reloadBinding(for: memberID)
        } catch is CancellationError {
            phase = .idle
        } catch let error as RelayDeploymentError {
            guard self.memberID == memberID else { return }
            if case .multipleAccounts(let accounts) = error {
                phase = .chooseAccount(accounts)
            } else {
                phase = .problem(Self.problem(for: error))
            }
        } catch {
            guard self.memberID == memberID else { return }
            phase = .problem(Self.problem(forBackend: error))
        }
    }

    private func currentToken(memberID: String) -> String? {
        if !trimmedInput.isEmpty { return trimmedInput }
        guard let stored = try? tokens.token(memberID: memberID), !stored.isEmpty else { return nil }
        return stored
    }

    private func advance(to step: RelayDeployStep) {
        if case .deploying = phase { phase = .deploying(step) }
    }

    private func reloadBinding(for memberID: String) async {
        do {
            let loaded = try await backend.relayBinding()
            guard self.memberID == memberID else { return }
            binding = loaded
            loadFailed = false
            if let loaded { updatedDeviceName = await deviceName(loaded.updatedDeviceID) } else { updatedDeviceName = nil }
        } catch {
            guard self.memberID == memberID else { return }
            loadFailed = true
        }
        if self.memberID == memberID { hasLoaded = true }
    }

    private static func problem(for error: RelayDeploymentError) -> RelayBindingProblem {
        switch error {
        case .tokenRejected: .tokenRejected
        case .tokenInactive: .tokenInactive
        case .insufficientPermission: .insufficientPermission
        case .noAccount: .noAccount
        case .unreachable: .unreachable
        case .cloudflare: .cloudflareRejected
        case .invalidResponse, .multipleAccounts: .somethingWentWrong
        }
    }

    /// 部署之後回報後台時丟出的錯誤(`BackendError`)。
    private static func problem(forBackend error: any Error) -> RelayBindingProblem {
        if case BackendError.signedOut = error { return .signedOut }
        if error is BackendError { return .reportFailed }
        return .somethingWentWrong
    }
}
