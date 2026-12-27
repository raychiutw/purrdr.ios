// 主機已連上、herdr 還沒準備好時的領域型別與主機操作(#1580、purrdr.host ADR-0040)。
import Foundation

/// 主機已連上,但 herdr 還沒準備好的原因。這不是連不上:不算離線、不觸發自動備援。
public enum HerdrUnreadiness: Sendable, Hashable {
    case notInstalled
    case notRunning
    /// 舊版主機服務不回報,或主機自己也判斷不了(`unknown` 與較新版本才有的值)。
    case undetermined

    /// 主機回報的狀態;`ready` 與沒回報是 `nil`。
    public init?(_ readiness: HostServiceProtocol.HerdrReadiness?) {
        switch readiness {
        case .notInstalled: self = .notInstalled
        case .notRunning: self = .notRunning
        case .unknown, .unrecognized: self = .undetermined
        case .ready, nil: return nil
        }
    }
}

/// 代為安裝或啟動失敗的原因。
public enum HerdrSetupFailure: Sendable, Hashable, CaseIterable {
    case network
    case verification
    case permission
    case unsupportedSystem
    case startFailed
    case timeout
    case other
}

/// herdr 還沒準備好時,主機服務手上的工作進行到哪。
public enum HerdrSetupActivity: Sendable, Equatable {
    case idle
    case installing
    case starting
    /// `detail` 是安裝程式或 herdr 的原始輸出,只給「詳細資訊」;唯讀裝置沒有。
    case failed(HerdrSetupFailure, detail: String?)
}

/// 主機回報的 herdr 準備進度。「已就緒卻還在安裝」之類的組合表達不出來。
public struct HerdrSetupReport: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case ready
        case notReady(HerdrUnreadiness, HerdrSetupActivity)
    }

    public var state: State
    /// 回應裡有這個版本不認得的值(記診斷用)。
    public var hasUnrecognizedValue: Bool

    public init(_ state: State, hasUnrecognizedValue: Bool = false) {
        self.state = state
        self.hasUnrecognizedValue = hasUnrecognizedValue
    }
}

/// 這台主機能不能代為安裝或啟動 herdr。
public struct HerdrSetupSupport: Sendable, Equatable {
    /// 主機回報的作業系統;舊版主機服務或不認得的值是 `nil`。
    public var system: HostOperatingSystem?
    /// 主機服務有 `herdr_setup`。
    public var canSetUp: Bool
    public var isReadOnly: Bool
    public var hasUnrecognizedValue: Bool

    public init(system: HostOperatingSystem?, canSetUp: Bool, isReadOnly: Bool, hasUnrecognizedValue: Bool = false) {
        self.system = system
        self.canSetUp = canSetUp
        self.isReadOnly = isReadOnly
        self.hasUnrecognizedValue = hasUnrecognizedValue
    }
}

/// 主機上的 herdr 準備:查能力、查狀態、代為安裝或啟動。
public protocol HerdrSetupHosting: Sendable {
    func herdrSetupSupport() async throws -> HerdrSetupSupport
    /// 任何主機服務版本都能問:沒有 `herdr_setup` 的主機以讀 Agent 列表判斷好了沒。
    func herdrSetupStatus() async throws -> HerdrSetupReport
    /// 依目前狀態安裝再啟動、只啟動或什麼都不做;工作在主機上跑,斷線與離開畫面都不中止。
    func startHerdrSetup() async throws -> HerdrSetupReport
}
