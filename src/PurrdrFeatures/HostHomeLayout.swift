import Foundation
import PurrdrCore

/// 主機詳細頁的區塊(#742、#851):由上到下依常用度排列。
enum HostHomeSection: Equatable {
    case status, usage, notifications, agents, tools, hostService, host, sync, remove
}

/// 帳號層級的功能:沒登入帳號時,主機首頁在對應的列顯示「需要登入帳號」。
enum HostAccountFeature: Equatable {
    case notifications, hostSync
}

enum HostAccountRequirement {
    /// 只有明確沒登入才要求;還在確認登入狀態(`.unknown`)時不先擋,避免啟動瞬間閃出提示。
    static func needsSignIn(_ feature: HostAccountFeature, phase: MemberModel.Phase) -> Bool {
        switch feature {
        case .notifications, .hostSync: phase == .signedOut
        }
    }
}

enum HostHomeLayout {
    /// 確定主機服務太舊(不含讀不到):舊主機各問一次的自動詢問只在這時觸發(#779)。
    static func needsHostServiceUpgrade(content: HostServiceStatusModel.Content) -> Bool {
        if case .needsNewerHostService = content { return true }
        return false
    }

    /// 「安裝或更新主機服務」入口(#778):有安裝器(SSH 主機)且主機服務太舊或讀不到時才有。
    static func offersHostServiceInstall(content: HostServiceStatusModel.Content, hasInstaller: Bool) -> Bool {
        guard hasInstaller else { return false }
        switch content {
        case .needsNewerHostService, .failed: return true
        case .loading, .loaded, .notInstalledCopy: return false
        }
    }

    /// 依這台主機的狀態決定首頁有哪些區塊(順序固定,由常用到低頻,移除主機在最底)。
    /// 連線方式、唯讀、主機服務版本不足的項目可見性沿用既有規則(`HostOverview`、`HostState.supports`),不在這裡新增判斷。
    static func sections(for overview: HostOverview, hasSync: Bool = false) -> [HostHomeSection] {
        var result: [HostHomeSection] = [.status]
        if overview.showsUsage { result.append(.usage) }
        if overview.status == .demo {
            if overview.showsLoginShell { result.append(.tools) }
            return result
        }
        if reachableForNotifications(overview.status) { result.append(.notifications) }
        if showsAgents(overview) { result.append(.agents) }
        if overview.showsLoginShell || showsShare(overview) { result.append(.tools) }
        if overview.showsHostService { result.append(.hostService) }
        if overview.isSaved {
            result.append(.host)
            if hasSync { result.append(.sync) }
            result.append(.remove)
        }
        return result
    }

    /// 通知:還沒配對、需要重新確認與 herdr 太舊時沒有。
    static func reachableForNotifications(_ status: HostOverview.Status) -> Bool {
        switch status {
        case .demo, .needsPairing, .needsReconfirmation, .herdrTooOld: false
        case .connecting, .online, .readOnly, .offline: true
        }
    }

    static func showsShare(_ overview: HostOverview) -> Bool {
        reachableForNotifications(overview.status) && overview.canShare
    }

    /// Agent 開關:要連得上(離線時不給改)且主機有主機設定。
    static func showsAgents(_ overview: HostOverview) -> Bool {
        switch overview.status {
        case .demo, .needsPairing, .needsReconfirmation, .herdrTooOld, .offline: false
        case .connecting, .online, .readOnly: overview.hasHostSettings
        }
    }

    /// 進階頁(Codex 啟動器、還原筆記):要連得上、主機有主機設定,而且有東西可改。
    static func showsAdvanced(_ overview: HostOverview, settings: HostSettings?) -> Bool {
        showsAgents(overview) && settings != nil
    }
}
