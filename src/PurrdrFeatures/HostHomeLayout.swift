import Foundation
import PurrdrCore

/// 主機詳細頁的區塊(#742、#851):由上到下依常用度排列。
enum HostHomeSection: Equatable {
    case status, usage, notifications, agents, tools, hostService, host, remove
}

/// 帳號層級的功能:沒登入帳號時,主機首頁在對應的列顯示「需要登入帳號」。
enum HostAccountFeature: Equatable {
    case notifications
    /// 中繼模式每次連線都要會員身分(#1208)。
    case relayMode
}

enum HostAccountRequirement {
    /// 只有明確沒登入才要求;還在確認登入狀態(`.unknown`)時不先擋,避免啟動瞬間閃出提示。
    static func needsSignIn(_ feature: HostAccountFeature, phase: MemberModel.Phase) -> Bool {
        switch feature {
        case .notifications, .relayMode: phase == .signedOut
        }
    }

    /// 已存的中繼主機在會員沒登入時:狀態要說明「需要登入帳號」並給出路(#1208);其他連線方式不受影響。
    static func relayHostNeedsSignIn(connection: HostConfiguration.ConnectionMethod?, phase: MemberModel.Phase) -> Bool {
        connection == .relay && needsSignIn(.relayMode, phase: phase)
    }
}

enum HostHomeLayout {
    /// 確定主機服務太舊(不含讀不到):舊主機各問一次的自動詢問只在這時觸發(#779)。
    static func needsHostServiceUpgrade(content: HostServiceStatusModel.Content) -> Bool {
        switch content {
        case .needsNewerHostService, .notInstalled: return true
        default: return false
        }
    }

    /// 舊主機自動詢問要帶到哪裡(A3):有安裝器(SSH)就是安裝流程;HTTPS 主機的更新在主機上跑指令,帶到說明頁;
    /// 兩者都沒有(還不知道新版、沒有指令)就不問,也不記成已問過。
    enum UpgradePromptDestination: Equatable { case install, updateInstructions }

    static func upgradePromptDestination(hasInstaller: Bool, hasUpdateInstructions: Bool) -> UpgradePromptDestination? {
        if hasInstaller { return .install }
        return hasUpdateInstructions ? .updateInstructions : nil
    }

    /// 「安裝或更新主機服務」入口(#778):有安裝器(SSH 主機)且主機服務太舊或讀不到時才有。
    static func offersHostServiceInstall(content: HostServiceStatusModel.Content, hasInstaller: Bool) -> Bool {
        guard hasInstaller else { return false }
        switch content {
        case .needsNewerHostService, .notInstalled, .failed: return true
        case .loading, .loaded, .notInstalledCopy: return false
        }
    }

    /// 依這台主機的狀態決定首頁有哪些區塊(順序固定,由常用到低頻,移除主機在最底)。
    /// 連線方式、唯讀、主機服務版本不足的項目可見性沿用既有規則(`HostOverview`、`HostState.supports`),不在這裡新增判斷。
    static func sections(for overview: HostOverview) -> [HostHomeSection] {
        var result: [HostHomeSection] = [.status]
        if overview.showsUsage { result.append(.usage) }
        if overview.status == .demo {
            if overview.showsLoginShell { result.append(.tools) }
            return result
        }
        if reachableForNotifications(overview.status) { result.append(.notifications) }
        if showsAgents(overview) { result.append(.agents) }
        if overview.showsLoginShell || showsShare(overview) || showsFileManagement(overview) { result.append(.tools) }
        if overview.showsHostService { result.append(.hostService) }
        if overview.isSaved {
            result.append(.host)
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

    /// 設定 > 一般 > 通知列不列這台主機:與主機詳細頁的「通知」列同一個判斷(W5);沒有總覽(主機不在了)也不列。
    static func listsInNotifications(_ status: HostOverview.Status?) -> Bool {
        status.map(reachableForNotifications) ?? false
    }

    static func showsShare(_ overview: HostOverview) -> Bool {
        reachableForNotifications(overview.status) && overview.canShare
    }

    /// 檔案管理開關(#1136):已存的主機、連得上時才有(範例主機沒有);唯讀裝置也能開(只瀏覽與下載)。
    static func showsFileManagement(_ overview: HostOverview) -> Bool {
        overview.isSaved && reachableForNotifications(overview.status)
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
