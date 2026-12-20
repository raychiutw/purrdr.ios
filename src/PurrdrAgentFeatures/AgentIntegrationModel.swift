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
        /// 被主機上的設定鎖住(Purrdr 不能改,重試沒用;說明依原因碼挑)。
        case locked(AgentActivationReason)
        /// 其他(連不上、主機的錯誤摘要…)。
        case other
    }

    public var reason: Reason
    /// 主機整理過的錯誤摘要(`.other` 才有)。
    public var detail: String?
    /// 在主機上自己執行的指令。
    public var manualCommand: String

    /// 能不能「再試一次」(再送一次啟用):鎖住與唯讀重試沒用。
    public var canRetry: Bool {
        switch reason {
        case .locked, .readOnly: false
        default: true
        }
    }

    public var message: String {
        switch reason {
        case .herdrNotFound: String(localized: "Purrdr can’t find herdr on this host. Install herdr first, then try again.")
        case .herdrTooOld: String(localized: "The herdr on this host is too old. Update herdr first, then try again.")
        case .agentNotFound: String(localized: "This agent isn’t installed on the host yet. Install it first, then try again.")
        case .unsupported: String(localized: "This agent can’t be set up from here yet.")
        case .permissionDenied: String(localized: "The host didn’t allow the change. Try the step below on the host.")
        case .hostServiceOutdated: String(localized: "Update Purrdr on the host first, then try again.")
        case .readOnly: String(localized: "This device can only look. Set it up from a device that can make changes.")
        case .locked(let reason): reason.lockedMessage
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

/// 一台主機的 Agent 設定狀態(#828、#1487):主機設定頁(A)以外的入口(新增聊天 B、聊天卡片 C)共用。
/// **啟用 Agent** 就是同意(ADR-0002、ADR-0020 補遺):沒有同意畫面與「之後再說」;狀態讀主機的 `agent_activation.status`,
/// 「再試一次」= 再送一次啟用(主機只補沒裝好的項目)。唯讀裝置只看狀態,不能送。
@MainActor
@Observable
public final class AgentIntegrationModel {
    public private(set) var statuses: [AgentID: AgentIntegrationStatus] = [:]
    /// 已經讀過主機的狀態(讀失敗不算;失敗時 `hasLoaded` 維持原值、原因在 `readFailure`)。
    public private(set) var hasLoaded = false
    /// 最近一次讀狀態失敗的原因(#949):讀成功就清掉。畫面據此說明並提供「再試一次」。
    public private(set) var readFailure: ReadFailure?

    @ObservationIgnored private let activation: any AgentActivationManaging
    @ObservationIgnored private let advertises: @MainActor () async -> Bool?
    @ObservationIgnored private let readOnly: @MainActor () -> Bool
    @ObservationIgnored private let reportUnknown: @MainActor (Set<InterpretationKind>) -> Void
    /// 這支裝置的啟用送出成功後通知(使用者決定:設定頁自己關掉的 Agent,聊天會自動重新啟用,設定頁的開關要跟著變成開啟)。
    @ObservationIgnored private let onActivated: @MainActor (AgentID) -> Void
    /// 已經自動送過啟用的 Agent(每個 Agent 每次只自動送一次;之後靠「再試一次」)。
    @ObservationIgnored private var autoEnabled: Set<AgentID> = []
    /// 這支裝置送出啟用時失敗的 Agent:狀態留著失敗,直到下一次 `enable`。
    @ObservationIgnored private var failedLocally: Set<AgentID> = []

    public init(
        activation: any AgentActivationManaging, advertises: @escaping @MainActor () async -> Bool? = { true },
        isReadOnly: @escaping @MainActor () -> Bool = { false },
        reportUnknown: @escaping @MainActor (Set<InterpretationKind>) -> Void = { _ in },
        onActivated: @escaping @MainActor (AgentID) -> Void = { _ in }
    ) {
        self.onActivated = onActivated
        self.activation = activation
        self.advertises = advertises
        readOnly = isReadOnly
        self.reportUnknown = reportUnknown
    }

    public var canInstall: Bool { !readOnly() }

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

    /// 這個 Agent 還需要處理(沒設定好或剛失敗,且重試有用)。
    public func needsInstall(_ agent: AgentID) -> Bool {
        switch status(for: agent) {
        case .needsInstall: true
        case .failed(let failure): failure.canRetry
        default: false
        }
    }

    /// 讀主機的啟用狀態(沒讀過才讀);讀不到時維持原狀、原因記在 `readFailure`。
    public func refreshIfNeeded() async {
        guard !hasLoaded else { return }
        await refresh()
    }

    /// 讀主機的啟用狀態。正在送出的不被覆蓋。
    public func refresh() async {
        switch await advertises() {
        case .some(false):
            readFailure = .hostServiceOutdated
            return
        default: break
        }
        let latest: [AgentActivation]
        do {
            latest = try await activation.agentActivations()
        } catch is CancellationError {
            return
        } catch {
            readFailure = Self.readFailure(from: error)
            return
        }
        readFailure = nil
        hasLoaded = true
        merge(latest, keepingRestart: true)
    }

    /// 「再試一次」與自動啟用:這支裝置啟用這種 Agent(已啟用而某項沒裝好時就是補裝);唯讀裝置不送。
    public func enable(_ agent: AgentID) async {
        guard canInstall, AgentIntegrationCatalog.isInstallable(agent) else { return }
        autoEnabled.insert(agent)
        failedLocally.remove(agent)
        statuses[agent] = .installing
        do {
            merge(try await activation.enableAgent(agent), keepingRestart: false)
            hasLoaded = true
            readFailure = nil
            onActivated(agent)
        } catch {
            failedLocally.insert(agent)
            statuses[agent] = .failed(Self.failure(from: error, agent: agent))
        }
    }

    /// 沒設定好的 Agent 自動送一次啟用(卡片出現時,使用者不必另外同意);已送過、唯讀、不需要時不做。
    public func enableIfNeeded(_ agent: AgentID) async {
        guard canInstall, !autoEnabled.contains(agent), status(for: agent) == .needsInstall else { return }
        await enable(agent)
    }

    private func merge(_ latest: [AgentActivation], keepingRestart: Bool) {
        let unknown = UnknownInterpretation.kinds(in: latest)
        if !unknown.isEmpty { reportUnknown(unknown) }
        for entry in latest where AgentIntegrationCatalog.isInstallable(entry.agent) {
            if keepingRestart {
                if case .installing = statuses[entry.agent] { continue }
                // 本機剛送出啟用失敗的結果,重讀不蓋掉(主機看起來只是「還沒裝」),直到使用者再試。
                if case .failed = statuses[entry.agent], failedLocally.contains(entry.agent) { continue }
                if case .installed = statuses[entry.agent], Self.status(of: entry) == .fine { continue }
            }
            statuses[entry.agent] = Self.status(of: entry)
        }
    }

    /// 一種 Agent 的主機回報 → 這個畫面的狀態。優先序:安裝中 > 失敗 > 被鎖住 > 還沒啟用或某項沒裝 > 要重開 > 沒事。
    static func status(of entry: AgentActivation) -> AgentIntegrationStatus {
        let agent = entry.agent
        if entry.hasItem(.installing) { return .installing }
        if let item = entry.firstItem(.failed) {
            return .failed(AgentIntegrationFailure(
                reason: Self.reason(ofFailed: item.reason), detail: nil, manualCommand: AgentIntegrationCatalog.manualCommand(for: agent)))
        }
        if let item = entry.firstItem(.locked) {
            return .failed(AgentIntegrationFailure(
                reason: .locked(AgentActivationReason(code: item.reason, state: .locked)), detail: nil,
                manualCommand: AgentIntegrationCatalog.manualCommand(for: agent)))
        }
        if !entry.isEnabled || entry.hasItem(.notInstalled) { return .needsInstall }
        if entry.restartRequired { return .installed(restartRequired: true) }
        return .fine
    }

    private static func reason(ofFailed code: String?) -> AgentIntegrationFailure.Reason {
        switch code {
        case "agent_integration_herdr_not_found": .herdrNotFound
        case "agent_integration_herdr_too_old": .herdrTooOld
        case "agent_integration_agent_not_found": .agentNotFound
        case "agent_integration_unsupported": .unsupported
        case "agent_integration_permission_denied": .permissionDenied
        default: .other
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
        switch error {
        case HostServiceError.hostServiceUpdateRequired: reason = .hostServiceOutdated
        case HostServiceError.readOnlyDevice: reason = .readOnly
        default: reason = .other
        }
        return AgentIntegrationFailure(reason: reason, detail: nil, manualCommand: command)
    }
}

extension AgentActivationReason {
    /// 被鎖住時每個原因碼一句白話下一步(purrdr.host#393);認不得的用通用說明。與設定頁的列共用同一組文字。
    public var lockedMessage: String {
        switch self {
        case .claudeSettingsLocked: String(localized: "Claude Code on the host is set to block this. Change that setting, then switch this on again")
        case .claudeSettingsUnreadable: String(localized: "Claude Code’s settings on the host can’t be read. Fix or delete that file, then switch this on again")
        case .codexConfigUnreadable: String(localized: "Codex’s settings on the host can’t be read. Fix or delete that file, then switch this on again")
        case .codexConfigReadOnly: String(localized: "Codex’s settings on the host can’t be changed. Make that file editable, then switch this on again")
        case .antigravityApprovalUnreadable: String(localized: "Antigravity’s approval settings on the host can’t be read. Fix or delete that file, then switch this on again")
        case .antigravityApprovalReadOnly: String(localized: "Antigravity’s approval settings on the host can’t be changed. Make that file editable, then switch this on again")
        case .antigravityUsageUnreadable: String(localized: "Antigravity’s usage settings on the host can’t be read. Fix or delete that file, then switch this on again")
        case .antigravityUsageReadOnly: String(localized: "Antigravity’s usage settings on the host can’t be changed. Make that file editable, then switch this on again")
        case .failed, .unrecognized: String(localized: "Blocked by a setting on the host")
        }
    }
}
