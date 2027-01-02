import Foundation
import PurrdrAgentFeatures
import PurrdrCore

/// 主機詳細頁的區塊(#742、#851、#1490、#1700):狀態 → ADE → 合併的設定區塊(沒有標題) → Agent → 移除主機。
enum HostHomeSection: Equatable, CaseIterable {
    case status, ades, settings, agents, remove
}

/// 只有畫面層才知道的有無(推播狀態、主機服務與 Agent 的 model),收成純值交給 `HostHomeLayout`,列的可見性只在那裡判斷。
struct HostHomeContent: Equatable {
    var notificationsEntry: Bool
    var hostServiceModel: Bool
    var agentSettingsModel: Bool
    /// 每個 ADE 的狀態;主機不能查詢時是 `.unavailable`,改用合併區塊裡的列。
    var ades: ADEStatusModel.Content = .unavailable

    /// 測試與「全都有」的情形。
    static let all = HostHomeContent(notificationsEntry: true, hostServiceModel: true, agentSettingsModel: true)

    /// 通知列:沒登入要顯示「需要登入帳號」,已登入要有這台主機的推播狀態才畫。
    static func notificationsEntry(needsSignIn: Bool, hasPushState: Bool) -> Bool { needsSignIn || hasPushState }
}

/// 合併的設定區塊裡的列(#1490),依宣告順序由上到下。
enum HostHomeRow: Hashable {
    /// 舊版主機服務才有這兩種:herdr 版本,與一個已設定來源的狀態(#1603)。
    case ade
    case source(AgentSourceStatus)
    case connection, notifications, fileManagement, loginShell, hostService, nameAndAppearance
}

/// 帳號層級的功能:沒登入帳號時,主機首頁在對應的列顯示「需要登入帳號」。
enum HostAccountFeature: Equatable {
    case notifications
}

enum HostAccountRequirement {
    /// 只有明確沒登入才要求;還在確認登入狀態(`.unknown`)時不先擋,避免啟動瞬間閃出提示。
    static func needsSignIn(_ feature: HostAccountFeature, phase: MemberModel.Phase) -> Bool {
        switch feature {
        case .notifications: phase == .signedOut
        }
    }
}

enum HostHomeLayout {
    /// 確定主機服務太舊(不含讀不到):舊主機各問一次的自動詢問只在這時觸發(#779)。
    static func needsHostServiceUpgrade(content: HostServiceStatusModel.Content) -> Bool {
        switch content {
        case .needsNewerHostService, .outdated, .notInstalled: return true
        default: return false
        }
    }

    /// 舊主機自動詢問要帶到哪裡(A3):有安裝器(SSH)就是安裝流程;HTTPS 與中繼主機能從 app 更新(`updatesInApp`)
    /// 就到主機服務頁按更新,不能的帶到同一頁的說明(在主機上跑指令);
    /// 兩者都沒有(還不知道新版、沒有指令)就不問,也不記成已問過。
    enum UpgradePromptDestination: Equatable { case install, updateInApp, updateInstructions }

    static func upgradePromptDestination(hasInstaller: Bool, updatesInApp: Bool, hasUpdateInstructions: Bool) -> UpgradePromptDestination? {
        if hasInstaller { return .install }
        if updatesInApp { return .updateInApp }
        return hasUpdateInstructions ? .updateInstructions : nil
    }

    /// 「安裝或更新主機服務」入口(#778):有安裝器(SSH 主機)且主機服務太舊或讀不到時才有。
    static func offersHostServiceInstall(content: HostServiceStatusModel.Content, hasInstaller: Bool) -> Bool {
        guard hasInstaller else { return false }
        switch content {
        case .needsNewerHostService, .outdated, .notInstalled, .failed: return true
        case .loading, .loaded, .notInstalledCopy: return false
        }
    }

    /// 依這台主機的狀態決定首頁有哪些區塊(順序固定:狀態、ADE、合併區塊、Agent、移除主機)。
    /// 各列的可見性沿用既有規則(`HostOverview`、`HostState.supports`),不在這裡新增判斷。
    static func sections(for overview: HostOverview, content: HostHomeContent) -> [HostHomeSection] {
        var result: [HostHomeSection] = [.status]
        if showsADEs(overview, content: content) { result.append(.ades) }
        if !settingsRows(for: overview, content: content).isEmpty { result.append(.settings) }
        if overview.status == .demo { return result }
        if showsAgents(overview), content.agentSettingsModel { result.append(.agents) }
        if overview.isSaved { result.append(.remove) }
        return result
    }

    /// 合併區塊內的列(#1490):(舊版主機服務才有)ADE 與其他對話來源、連線方式、主機通知、檔案管理、登入 Shell、(分享,#1491 移除)、主機服務、名稱與外觀。
    /// 只回真的會畫的列(畫面層的有無由 `content` 帶進來),畫面照畫、不再判斷。範例主機只有登入 Shell。
    static func settingsRows(for overview: HostOverview, content: HostHomeContent) -> [HostHomeRow] {
        let sources = showsSources(overview) && content.ades == .unavailable ? overview.sources.map(HostHomeRow.source) : []
        if overview.status == .demo { return sources + (overview.showsLoginShell ? [.loginShell] : []) }
        var rows: [HostHomeRow] = []
        if overview.adeValue != nil, content.ades == .unavailable { rows.append(.ade) }
        rows += sources
        if overview.isSaved { rows.append(.connection) }
        if reachableForNotifications(overview.status), content.notificationsEntry { rows.append(.notifications) }
        if showsFileManagement(overview) { rows.append(.fileManagement) }
        if overview.showsLoginShell { rows.append(.loginShell) }
        if overview.showsHostService, content.hostServiceModel { rows.append(.hostService) }
        if overview.isSaved { rows.append(.nameAndAppearance) }
        return rows
    }

    static func showsADEs(_ overview: HostOverview, content: HostHomeContent) -> Bool {
        showsSources(overview) && content.ades != .unavailable
    }

    /// 來源狀態是主機回報的:讀不到主機時舊的狀態不拿出來。
    static func showsSources(_ overview: HostOverview) -> Bool {
        switch overview.status {
        case .needsPairing, .needsReconfirmation, .offline: false
        case .demo, .connecting, .online, .readOnly, .herdrTooOld, .herdrNotReady: true
        }
    }

    /// 通知:還沒配對、需要重新確認與 herdr 太舊時沒有。
    static func reachableForNotifications(_ status: HostOverview.Status) -> Bool {
        switch status {
        case .demo, .needsPairing, .needsReconfirmation, .herdrTooOld: false
        case .connecting, .online, .readOnly, .offline, .herdrNotReady: true
        }
    }

    /// 檔案管理開關(#1136):已存的主機、連得上時才有(範例主機沒有);唯讀裝置也能開(只瀏覽與下載)。
    static func showsFileManagement(_ overview: HostOverview) -> Bool {
        overview.isSaved && reachableForNotifications(overview.status)
    }

    /// Agent 開關:要連得上(離線時不給改)且主機有主機設定。
    static func showsAgents(_ overview: HostOverview) -> Bool {
        switch overview.status {
        case .demo, .needsPairing, .needsReconfirmation, .herdrTooOld, .offline, .herdrNotReady: false
        case .connecting, .online, .readOnly: overview.hasHostSettings
        }
    }

    /// 主機服務頁的「維護」區(P12、#1264):還原 Purrdr 對筆記的修改,Purrdr 改過才有(有 model 而且已同意)。
    static func showsMaintenance(hasNotesModel: Bool, isGranted: Bool) -> Bool {
        hasNotesModel && isGranted
    }
}
