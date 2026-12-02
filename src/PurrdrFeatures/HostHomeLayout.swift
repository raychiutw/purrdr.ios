import Foundation
import PurrdrCore

/// 主機首頁的區塊(#742,方案 B「攤平首頁」):由上到下依常用度排列。
enum HostHomeSection: Equatable {
    case status, usage, notifications, agents, tools, hostService, host, sync, remove
}

/// 主機 tab 從首頁算起的頁面(#742):最深 2 階。
enum HostPageKind: CaseIterable {
    case home, addGuide, connectionSettings, share, hostServiceUpdate, loginShell, importFailed, allUsage

    /// 從主機 tab 首頁算起的階數(首頁 = 第 1 階):首頁以外的頁面都是從首頁推進去的第 2 階,不再往下。
    /// 新增頁面要在這裡表態;低頻或進階的內容用首頁的展開(Disclosure),不開第 3 階。
    var depth: Int {
        switch self {
        case .home: 1
        case .addGuide, .connectionSettings, .share, .hostServiceUpdate, .loginShell, .importFailed, .allUsage: 2
        }
    }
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
}
