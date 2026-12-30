// 主機代為更新 herdr 的領域型別與主機操作(#1733、purrdr.host#575,能力 `herdr_update`)。
import Foundation

/// herdr 怎麼更新。`unknown` 是主機判斷不出來,`unrecognized` 是較新主機才有的值。
public enum HerdrUpdateMethod: Sendable, Equatable {
    /// 主機服務代為執行 herdr 自己的更新;不會結束正在執行的 Agent 與終端機。
    case byPurrdr
    case homebrew
    case mise
    case nix
    case needsPermission
    /// 新版接不上正在執行的 herdr,要先結束它;主機不代做。
    case sessionsMustStop
    case notInstalled
    case unknown
    case unrecognized
}

/// 一次查詢的結果:版本與怎麼更新。
public struct HerdrUpdateCheck: Sendable, Equatable {
    public var installedVersion: String?
    /// 正在執行的 herdr;比 `installedVersion` 舊時,重新啟動 herdr 才會全部換成新版。
    public var runningVersion: String?
    public var latestVersion: String?
    /// 不知道時是 `nil`,**不可當成已是最新**。
    public var updateAvailable: Bool?
    public var method: HerdrUpdateMethod
    /// 主機給的、使用者自己在主機上更新的指令。
    public var command: String?

    public init(
        installedVersion: String? = nil, runningVersion: String? = nil, latestVersion: String? = nil,
        updateAvailable: Bool? = nil, method: HerdrUpdateMethod, command: String? = nil
    ) {
        self.installedVersion = installedVersion
        self.runningVersion = runningVersion
        self.latestVersion = latestVersion
        self.updateAvailable = updateAvailable
        self.method = method
        self.command = command
    }
}

/// 更新失敗的原因。
public enum HerdrUpdateFailure: Sendable, Equatable, CaseIterable {
    case network
    case verification
    case permission
    case packageManager
    case sessionsMustStop
    case notInstalled
    case timeout
    case other
}

/// 更新的進度。
public struct HerdrUpdateProgress: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case updating
        case done
        /// `detail` 是 herdr 的原始輸出,只給「詳細資訊」;`command` 是主機給的指令。唯讀裝置兩者都沒有。
        case failed(HerdrUpdateFailure, detail: String?, command: String?)
    }

    public var phase: Phase
    public var fromVersion: String?
    public var toVersion: String?
    /// 回應裡有這個版本不認得的值(記診斷用)。
    public var hasUnrecognizedValue: Bool

    public init(_ phase: Phase, fromVersion: String? = nil, toVersion: String? = nil, hasUnrecognizedValue: Bool = false) {
        self.phase = phase
        self.fromVersion = fromVersion
        self.toVersion = toVersion
        self.hasUnrecognizedValue = hasUnrecognizedValue
    }
}

/// 主機上的 herdr 更新:查版本、代為更新、查進度。
public protocol HerdrUpdating: Sendable {
    func hostAdvertises(_ feature: HostServiceFeature) async -> Bool?
    func isReadOnlyDevice() async throws -> Bool
    func herdrUpdateCheck() async throws -> HerdrUpdateCheck
    func herdrUpdateStatus() async throws -> HerdrUpdateProgress
    /// 寫入類:送出後沒收到回覆時**不可自動重送**,改讀進度確認。
    func startHerdrUpdate() async throws -> HerdrUpdateProgress
}
