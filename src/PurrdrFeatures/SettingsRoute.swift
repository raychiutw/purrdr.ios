import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 設定 tab 內 push 的畫面(ADR-0025):單一路徑模型,每個路由有標題與父路由。
enum SettingsRoute: Hashable {
    /// 主機詳細頁(標題是主機名稱);在設定瀏覽主機不改選取中主機。
    case host(HostSelection)
    /// 新增主機引導(#341)。
    case addHost
    /// 新增主機引導的捷徑(#344):匯入連結直接到測試連線／配對。
    case importGuide(URL)
    /// 帶中繼欄位的配對 QR code(#1045):直接中繼配對,不經 HTTPS 測試頁;入口不可用時說明原因與下一步。
    case relayImport(URL)
    /// 匯入的連結不是 Purrdr 主機，或是新版 app 做的。
    case importFailed
    /// 配對引導:同步來還沒配對的主機直接到配對。
    case pairGuide(UUID)
    /// 連線設定:連線方式、位址、登入、配對碼、測試連線。
    case connectionSettings(UUID)
    case share(UUID)
    case hostServiceUpdate(UUID)
    /// 主機服務沒裝、太舊或連不上時:檢查、同意、代裝或更新(#778,ADR-0018)。
    case hostServiceInstall(UUID)
    /// 工具區的登入 Shell(預設選這台主機)。
    case loginShell(HostSelection)
    /// 所有主機用量頁(#794、ADR-0023):直接在設定底下。
    case allUsage
    /// 帳號頁(#852):已登入是會員資訊與各列,沒登入是登入／加入的選擇頁。直接在設定底下。
    case account
    /// Purrdr Plus 頁(帳號頁的一列)。
    case plus
    /// 通知裝置頁(帳號頁的一列)。
    case pushDevices
    /// 登入方式頁(帳號頁的一列)。
    case signInMethods
    /// 已登入裝置頁(帳號頁的一列)。
    case signInDevices
    /// 沒登入流程推入的頁:登入、加入與加入的各步驟(接在帳號頁後面)。
    case accountEntry(AccountEntryFlow.Page)
    /// 主機通知子頁(#854):開關、通知種類、測試通知。
    case notifications(HostSelection)
    /// Agent 列表子頁(#854):這台主機的每種 Agent。
    case agents(HostSelection)
    /// 某種 Agent 的詳細頁(#854):啟用、偵測結果、Hook 與手機核准(第 4 層)。
    case agent(HostSelection, AgentID)
    /// 主機服務子頁(#855):版本、自動更新、怎麼更新、已配對裝置。
    case hostService(UUID)
    /// 已配對裝置清單頁(#855,主機服務底下)。
    case pairedDevices(UUID)
    /// 主機名稱編輯頁(#855)。
    case hostName(UUID)
    /// 外觀子頁(#855):主機圖示、主題色。
    case appearance(UUID)
    /// 進階子頁(#855):Codex 啟動器、還原筆記。
    case advanced(UUID)
    /// 一般設定:所有主機的通知總覽與通知裝置捷徑(#853)。
    case generalNotifications
    /// 一般設定:即時動態的狀態與「重新顯示」(#987)。
    case liveActivity
    /// 一般設定:App 外觀(#853)。
    case generalAppearance
    /// 一般設定:Return 送出、觸覺、送出可撤回、用量顯示(#853)。
    case chatAndInput
    /// 一般設定:App 鎖(#853)。
    case appLock
    /// 一般設定:Demo 模式(#853)。
    case demoMode
    /// 支援:歡迎頁、評分、聯絡、診斷(#853)。
    case support
    /// 關於:版本、隱私權政策、授權(#853)。
    case about

    /// 頁面標題:等於父頁上點進來的那一列的文字。
    var title: SettingsRouteTitle {
        switch self {
        case .host(let selection): .hostName(selection)
        case .addHost, .importGuide, .relayImport: .text("Add Host")
        case .importFailed: .text("Can’t Add This Host")
        case .pairGuide: .text("Enter Pairing Code")
        case .connectionSettings: .text("Connection Settings")
        case .share: .text("Share…")
        case .hostServiceUpdate: .text("How to Update the Host Service")
        case .hostServiceInstall: .text("Install or Update the Host Service")
        case .loginShell: .text("Login Shell")
        case .allUsage: .text("Usage on All Hosts")
        case .account: .text("Account")
        case .plus: .text("Purrdr Plus")
        case .pushDevices: .text("Notification Devices")
        case .signInMethods: .text("Sign-In Methods")
        case .signInDevices: .text("Signed-In Devices")
        case .accountEntry(.signIn): .text("Sign In")
        case .accountEntry: .text("Join as a Member")
        case .notifications: .text("Notifications")
        case .agents: .text("Agent")
        case .agent(_, let agent): .agentName(agent)
        case .hostService: .text("Host Service")
        case .pairedDevices: .text("Paired Devices")
        case .hostName: .text("Name")
        case .appearance: .text("Appearance")
        case .advanced: .text("Advanced")
        case .generalNotifications: .text("Notifications")
        case .liveActivity: .text("Live Activity")
        case .generalAppearance: .text("Appearance")
        case .chatAndInput: .text("Chat and Input")
        case .appLock: .text("App Lock")
        case .demoMode: .text("Demo Mode")
        case .support: .text("Support")
        case .about: .text("About")
        }
    }

    /// 父路由;`nil` 是設定根頁。
    var parent: SettingsRoute? {
        switch self {
        case .host, .addHost, .importGuide, .relayImport, .importFailed, .allUsage, .account,
            .generalNotifications, .liveActivity, .generalAppearance, .chatAndInput, .appLock, .demoMode, .support, .about:
            nil
        case .plus, .pushDevices, .signInMethods, .signInDevices, .accountEntry: .account
        case .pairGuide(let id), .connectionSettings(let id), .share(let id), .hostServiceUpdate(let id),
            .hostServiceInstall(let id), .hostService(let id), .hostName(let id), .appearance(let id), .advanced(let id):
            .host(.host(id))
        case .pairedDevices(let id): .hostService(id)
        case .loginShell(let selection), .notifications(let selection), .agents(let selection): .host(selection)
        case .agent(let selection, _): .agents(selection)
        }
    }

    /// 路由所屬的主機 id(範例主機與沒有主機的頁面是 `nil`)。
    var hostID: UUID? {
        switch self {
        case .host(.host(let id)), .loginShell(.host(let id)), .notifications(.host(let id)), .agents(.host(let id)),
            .agent(.host(let id), _), .pairGuide(let id), .connectionSettings(let id), .share(let id),
            .hostServiceUpdate(let id), .hostServiceInstall(let id), .hostService(let id), .pairedDevices(let id),
            .hostName(let id), .appearance(let id), .advanced(let id):
            id
        case .host(.demo), .loginShell(.demo), .notifications(.demo), .agents(.demo), .agent(.demo, _), .addHost, .importGuide, .relayImport, .importFailed,
            .allUsage, .account, .plus, .pushDevices, .signInMethods, .signInDevices, .accountEntry,
            .generalNotifications, .liveActivity, .generalAppearance, .chatAndInput, .appLock, .demoMode, .support, .about:
            nil
        }
    }

    /// 路由所屬的主機(範例主機也算);沒有主機的頁面是 `nil`。
    var hostSelection: HostSelection? {
        switch self {
        case .host(let selection), .loginShell(let selection), .notifications(let selection), .agents(let selection),
            .agent(let selection, _):
            return selection
        default: return hostID.map { HostSelection.host($0) }
        }
    }
}

/// 設定根頁「一般」區的分類(#853):通知、外觀、聊天與輸入、App 鎖、Demo 模式,每類點進去是一頁短頁。
enum GeneralSettingsCategory: Equatable, CaseIterable {
    case notifications, liveActivity, appearance, chatAndInput, appLock, demoMode

    /// 這個版本有的分類,順序固定;即時動態、App 鎖與 Demo 入口沒有 model 時不列(不留空白頁)。
    static func categories(hasLiveActivity: Bool, hasAppLock: Bool, hasDemo: Bool) -> [GeneralSettingsCategory] {
        allCases.filter { category in
            switch category {
            case .liveActivity: hasLiveActivity
            case .appLock: hasAppLock
            case .demoMode: hasDemo
            case .notifications, .appearance, .chatAndInput: true
            }
        }
    }

    var route: SettingsRoute {
        switch self {
        case .notifications: .generalNotifications
        case .liveActivity: .liveActivity
        case .appearance: .generalAppearance
        case .chatAndInput: .chatAndInput
        case .appLock: .appLock
        case .demoMode: .demoMode
        }
    }

    var systemImage: String {
        switch self {
        case .notifications: "bell"
        case .liveActivity: "platter.filled.bottom.iphone"
        case .appearance: "circle.lefthalf.filled"
        case .chatAndInput: "keyboard"
        case .appLock: "lock"
        case .demoMode: "play.circle"
        }
    }

    /// UI 測試識別碼;和子頁內的列(`settings.appearance` 等)分開。
    var identifier: String {
        switch self {
        case .notifications: "settings.nav.notifications"
        case .liveActivity: "settings.nav.liveActivity"
        case .appearance: "settings.nav.appearance"
        case .chatAndInput: "settings.nav.chatAndInput"
        case .appLock: "settings.nav.appLock"
        case .demoMode: "settings.nav.demoMode"
        }
    }
}

/// 路由的標題:固定文字(英文 key,由畫面本地化)或某台主機的名稱。
enum SettingsRouteTitle: Equatable {
    case text(String)
    case hostName(HostSelection)
    /// Agent 的顯示名稱(例如 Claude Code)。
    case agentName(AgentID)
}

extension SettingsRoute: HidesTabBarOnPush {
    /// 只有登入 Shell 隱藏;其餘頁保留 tab bar。
    var hidesTabBar: Bool {
        if case .loginShell = self { return true }
        return false
    }
}

/// 設定 tab 的導覽與刪除確認(#235、#851)。
@MainActor
@Observable
final class SettingsFlow {
    var path: [SettingsRoute] = [] {
        // 使用者自己退回要求登入的那一頁(或更前面):不再當成登入要求,之後從帳號卡進帳號頁登入不會被踢回。
        didSet {
            if let depth = signInReturnDepth, path.count <= depth { signInReturnDepth = nil }
        }
    }

    /// 要求登入時原頁以上(含)的層數;登入完成時退回這麼多層。`nil` 是沒有登入要求。
    private var signInReturnDepth: Int?

    /// 路徑上最後一個帶主機的頁面所屬的主機:在設定瀏覽的主機,不是選取中主機。
    var browsingHost: HostSelection? {
        path.last(where: { $0.hostSelection != nil })?.hostSelection
    }

    /// 點主機清單的一列:推入那台主機的詳細頁。
    func openHost(_ selection: HostSelection) {
        path.append(.host(selection))
    }

    /// 從外部(主機服務通知)開那台主機的編輯器:換掉原本推入的畫面。
    func openEditor(of id: UUID) {
        path = [.host(.host(id)), .connectionSettings(id)]
    }

    /// 引導最後一頁的「Pair This Host First」:換成那台主機的配對引導。
    func openPairing(of id: UUID) {
        path = [.host(.host(id)), .pairGuide(id)]
    }

    // MARK: - 帳號(#852)

    /// 路徑上有沒有帳號頁(離開帳號頁時重設沒登入流程)。
    var isOnAccount: Bool { path.contains(.account) }

    /// 點設定根頁的帳號卡、通知或外部開帳號頁:換成只有帳號頁的路徑。
    func openAccount() {
        path = [.account]
    }

    /// 一般設定通知頁的「通知裝置」捷徑:通知裝置只從帳號頁進,深度與其他入口一致,所以換成帳號頁的路徑。
    func openPushDevices() {
        path = [.account, .pushDevices]
    }

    /// 需要登入的入口(主機頁通知與主機同步的「登入」):在同一個堆疊推入帳號頁,登入完成後回到原頁。
    func requestSignIn() {
        signInReturnDepth = path.count
        path.append(.account)
    }

    /// 登入(或加入)流程走完:若這次是被要求登入,退回原頁;從帳號卡進來的留在帳號頁。
    func signInFinished() {
        guard let depth = signInReturnDepth else { return }
        signInReturnDepth = nil
        path = Array(path.prefix(depth))
    }

    /// 路徑上接在帳號頁後面的沒登入流程頁。
    var entryPagesOnPath: [AccountEntryFlow.Page] {
        path.compactMap { route in
            if case .accountEntry(let page) = route { page } else { nil }
        }
    }

    /// 沒登入流程的頁面堆疊(由流程狀態推導)改變:接在帳號頁後面;路徑上沒有帳號頁時不動。
    func showEntryPages(_ pages: [AccountEntryFlow.Page]) {
        guard let accountIndex = path.lastIndex(of: .account) else { return }
        let next = Array(path.prefix(through: accountIndex)) + pages.map(SettingsRoute.accountEntry)
        if path != next { path = next }
    }

    /// 加入流程第 2 步起左上的關閉:收掉流程的頁,留在帳號頁。
    func closeEntry() {
        showEntryPages([])
    }

    /// 在帳號頁開通 Purrdr Plus 後:收起 Purrdr Plus 頁回帳號頁(開帳號頁時讀回訂閱不算剛開通)。
    func plusActivated() {
        guard path.last == .plus else { return }
        path.removeLast()
    }

    /// 等確認的刪除;有值時顯示確認對話框。
    var pendingDeletion: HostDeletionRequest?

    /// 滑動或選單的「刪除」:先問，不直接刪。
    func requestDeletion(of id: UUID, name: String) {
        pendingDeletion = HostDeletionRequest(id: id, name: name)
    }

    func cancelDeletion() {
        pendingDeletion = nil
    }

    /// 使用者確認後刪掉對話框顯示的那台。帶著 `request`:按下時系統先收起對話框，`pendingDeletion` 已被清掉。
    func confirmDeletion(of request: HostDeletionRequest, _ delete: (UUID) async throws -> Void) async throws {
        pendingDeletion = nil
        try await delete(request.id)
    }
}

/// 等使用者確認的刪除主機。
struct HostDeletionRequest: Equatable {
    var id: UUID
    var name: String
}
