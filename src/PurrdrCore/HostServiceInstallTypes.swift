import Foundation

/// 代裝主機服務會改動主機的項目(同意畫面逐項列出)。
public enum HostServiceInstallChange: Sendable, Hashable, CaseIterable {
    case hostService
    case autostart
    case agentHooks
    case eventLog
}

/// 使用者對全部改動項目的同意。沒有它就不能呼叫安裝。
public struct HostServiceInstallConsent: Sendable, Equatable {
    /// 使用者看過並同意了哪些項目;少任何一項都不算同意。
    public init?(acknowledging changes: some Collection<HostServiceInstallChange>) {
        guard Set(changes) == Set(HostServiceInstallChange.allCases) else { return nil }
    }
}

/// 安裝或還原失敗時，畫面要說明的原因。
public enum HostServiceInstallProblem: Sendable, Equatable {
    case consentRequired
    case autostartFailed
    case portTaken
    case cannotWrite
    case unsupportedHost
    case downloadFailed
    case other
}

/// 安裝或還原失敗:原因加主機的原文(進階資訊)。
public struct HostServiceInstallFailure: Error, Equatable, Sendable {
    public var problem: HostServiceInstallProblem
    public var detail: String

    public init(problem: HostServiceInstallProblem, detail: String) {
        self.problem = problem
        self.detail = detail
    }
}

/// 加入主機時的檢查結果。
public enum HostServiceCheck: Sendable, Equatable {
    case installed(version: String?)
    case notInstalled
}

/// 安裝成功的結果。
public struct HostServiceInstallation: Sendable, Equatable {
    public var httpsAddress: String?
    public var bridgeExecutable: String?
    public var warnings: [String]

    public init(httpsAddress: String? = nil, bridgeExecutable: String? = nil, warnings: [String] = []) {
        self.httpsAddress = httpsAddress
        self.bridgeExecutable = bridgeExecutable
        self.warnings = warnings
    }
}
