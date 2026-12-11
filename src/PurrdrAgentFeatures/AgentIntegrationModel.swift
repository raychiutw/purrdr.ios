import Foundation
import Observation
import PurrdrCore

/// 安裝失敗的原因(#828):畫面顯示說明、「再試一次」與可拷貝的手動指令。
public struct AgentIntegrationFailure: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// 主機上找不到 herdr。
        case herdrNotFound
        /// herdr 太舊。
        case herdrTooOld
        /// 這個 Agent 還沒裝在主機上。
        case agentNotFound
        case unsupported
        case permissionDenied
        /// 主機服務太舊,還不能代裝。
        case hostServiceOutdated
        /// 唯讀裝置。
        case readOnly
        /// 其他(連不上、主機的錯誤摘要…)。
        case other
    }

    public var reason: Reason
    /// 主機整理過的錯誤摘要(`.other` 才有)。
    public var detail: String?
    /// 在主機上自己執行的指令。
    public var manualCommand: String

    public var message: String {
        switch reason {
        case .herdrNotFound: String(localized: "Purrdr can’t find herdr on this host. Install herdr first, then try again.")
        case .herdrTooOld: String(localized: "The herdr on this host is too old. Update herdr first, then try again.")
        case .agentNotFound: String(localized: "This agent isn’t installed on the host yet. Install it first, then try again.")
        case .unsupported: String(localized: "This agent can’t be set up from here yet.")
        case .permissionDenied: String(localized: "The host didn’t allow the change. Try the step below on the host.")
        case .hostServiceOutdated: String(localized: "Update Purrdr on the host first, then try again.")
        case .readOnly: String(localized: "This device can only look. Set it up from a device that can make changes.")
        case .other: detail ?? String(localized: "Something went wrong. Try again, or use the step below on the host.")
        }
    }
}

/// 一個 Agent 在這個畫面上的安裝狀態。
public enum AgentIntegrationStatus: Equatable, Sendable {
    /// 還不知道(沒讀到狀態)。
    case unknown
    /// 不用處理(已是最新、這種 Agent 沒有整合)。
    case fine
    case needsInstall
    case installing
    /// 裝好了;`restartRequired` 為真時已在跑的 Agent 要重開才生效。
    case installed(restartRequired: Bool)
    case failed(AgentIntegrationFailure)
}

/// 一台主機的 Agent 整合(#828):偵測、同意、安裝與失敗說明。主機設定頁(A)、新增聊天(B)與聊天卡片(C)共用。
///
/// 同意前不寫主機;同意存在每台主機一次;「之後再說」被記住。唯讀裝置只看狀態,不能安裝。
@MainActor
@Observable
public final class AgentIntegrationModel {
    public private(set) var statuses: [AgentID: AgentIntegrationStatus] = [:]
    /// 已經讀過主機的狀態(讀失敗不算;失敗時 `hasLoaded` 維持原值、原因在 `readFailure`)。
    public private(set) var hasLoaded = false
    /// 最近一次讀狀態失敗的原因(#949):讀成功就清掉。畫面據此說明「為什麼沒有開啟鈕」並提供「再試一次」。
    public private(set) var readFailure: ReadFailure?
    /// 等使用者同意中的 Agent(同意畫面顯示中)。
    public private(set) var pendingConsent: AgentID?
    /// 同意或「之後再說」的紀錄變動時遞增,讓畫面重新讀取(存放區不是 observable)。
    private var consentRevision = 0

    @ObservationIgnored private let provider: any AgentIntegrationProviding
    @ObservationIgnored private let consent: any AgentIntegrationConsentStoring
    @ObservationIgnored private let hostKey: String
    @ObservationIgnored private let readOnly: @MainActor () -> Bool

    public init(
        provider: any AgentIntegrationProviding, consent: any AgentIntegrationConsentStoring, hostKey: String,
        isReadOnly: @escaping @MainActor () -> Bool = { false }
    ) {
        self.provider = provider
        self.consent = consent
        self.hostKey = hostKey
        readOnly = isReadOnly
    }

    public var canInstall: Bool { !readOnly() }

    public var hasConsent: Bool {
        _ = consentRevision
        return consent.hasConsent(hostKey: hostKey)
    }

    public var isDeferred: Bool {
        _ = consentRevision
        return consent.isDeferred(hostKey: hostKey)
    }

    /// 讀不到整合狀態的原因(#949)。
    public enum ReadFailure: Equatable, Sendable {
        /// 連不上主機(或其他錯誤)。
        case unreachable
        /// 主機服務太舊。
        case hostServiceOutdated
        /// 這支裝置只能看。
        case readOnly

        public var message: String {
            switch self {
            case .unreachable: String(localized: "Can’t reach the host right now.")
            case .hostServiceOutdated: String(localized: "Update Purrdr on the host first, then try again.")
            case .readOnly: String(localized: "This device can only look. Set it up from a device that can make changes.")
            }
        }
    }

    public func status(for agent: AgentID) -> AgentIntegrationStatus { statuses[agent] ?? .unknown }

    /// 這個 Agent 還需要安裝(沒裝、太舊,或剛裝失敗)。
    public func needsInstall(_ agent: AgentID) -> Bool {
        switch status(for: agent) {
        case .needsInstall, .failed: true
        default: false
        }
    }

    /// 有 Agent 需要安裝。
    public var hasAgentNeedingInstall: Bool { statuses.keys.contains(where: needsInstall) }

    /// 該不該主動詢問(跳同意畫面):有需要安裝的、這台主機還沒同意過、沒按過「之後再說」、而且這支裝置能安裝。
    public var shouldAskProactively: Bool {
        canInstall && hasAgentNeedingInstall && !hasConsent && !isDeferred
    }

    /// 讀主機的整合狀態(沒讀過才讀);讀不到時維持原狀、原因記在 `readFailure`,不影響其他畫面。
    public func refreshIfNeeded() async {
        guard !hasLoaded else { return }
        await refresh()
    }

    /// 讀主機的整合狀態。正在安裝的不被覆蓋。
    public func refresh() async {
        let entries: [AgentIntegrationEntry]
        do {
            entries = try await provider.status()
        } catch is CancellationError {
            return
        } catch {
            readFailure = Self.readFailure(from: error)
            return
        }
        readFailure = nil
        hasLoaded = true
        for entry in entries where AgentIntegrationCatalog.isInstallable(entry.agent) {
            if case .installing = statuses[entry.agent] { continue }
            if case .installed = statuses[entry.agent], entry.state == .current { continue }
            statuses[entry.agent] = entry.needsInstall ? .needsInstall : .fine
        }
    }

    /// 使用者要安裝:還沒同意就先請他同意(此時不寫主機),同意過直接安裝。
    public func requestInstall(_ agent: AgentID) async {
        guard canInstall, AgentIntegrationCatalog.isInstallable(agent) else { return }
        guard hasConsent else {
            pendingConsent = agent
            return
        }
        await runInstall(agent)
    }

    /// 使用者在同意畫面按「同意並安裝」:記下這台主機的同意,安裝等著的那一個。
    /// 按鈕要呼叫這個:**同步**取走確認狀態(記下同意、清掉 `pendingConsent`),再開 Task 安裝(#1002);
    /// 若在按鈕裡包 `Task { await confirm…() }`,等 Task 開始時確認狀態可能已被畫面收掉、什麼都不裝。
    @discardableResult
    public func acceptConsent() -> Task<Void, Never>? {
        guard let agent = pendingConsent else { return nil }
        consent.recordConsent(hostKey: hostKey)
        consent.setDeferred(false, hostKey: hostKey)
        consentRevision += 1
        pendingConsent = nil
        return Task { await runInstall(agent) }
    }

    /// 同 `acceptConsent()`,等安裝做完才返回(測試與流程內呼叫用)。
    public func confirmConsent() async {
        await acceptConsent()?.value
    }

    /// 同意畫面按「取消」:什麼都沒寫,下次還會問。
    public func cancelConsent() {
        pendingConsent = nil
    }

    /// 「之後再說」:被記住,不再主動詢問(設定列與聊天卡片照舊)。
    public func deferForLater() {
        pendingConsent = nil
        consent.setDeferred(true, hostKey: hostKey)
        consentRevision += 1
    }

    private func runInstall(_ agent: AgentID) async {
        statuses[agent] = .installing
        do {
            let outcome = try await provider.install(agent)
            statuses[agent] = .installed(restartRequired: outcome.restartRequired)
        } catch {
            statuses[agent] = .failed(Self.failure(from: error, agent: agent))
        }
    }

    static func readFailure(from error: any Error) -> ReadFailure {
        switch error {
        case HostServiceError.hostServiceUpdateRequired: .hostServiceOutdated
        case HostServiceError.readOnlyDevice: .readOnly
        default: .unreachable
        }
    }

    static func failure(from error: any Error, agent: AgentID) -> AgentIntegrationFailure {
        let command = AgentIntegrationCatalog.manualCommand(for: agent)
        let reason: AgentIntegrationFailure.Reason
        var detail: String?
        switch error {
        case AgentIntegrationError.herdrNotFound: reason = .herdrNotFound
        case AgentIntegrationError.herdrTooOld: reason = .herdrTooOld
        case AgentIntegrationError.agentNotFound: reason = .agentNotFound
        case AgentIntegrationError.unsupported: reason = .unsupported
        case AgentIntegrationError.permissionDenied: reason = .permissionDenied
        case AgentIntegrationError.failed(let summary):
            reason = .other
            detail = summary.isEmpty ? nil : summary
        case HostServiceError.hostServiceUpdateRequired: reason = .hostServiceOutdated
        case HostServiceError.readOnlyDevice: reason = .readOnly
        default: reason = .other
        }
        return AgentIntegrationFailure(reason: reason, detail: detail, manualCommand: command)
    }
}
