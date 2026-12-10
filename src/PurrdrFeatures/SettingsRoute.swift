import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 設定 tab 內 push 的畫面(ADR-0025):單一路徑模型;「返回」的唯一真相是 NavigationStack 的 path,不另養父路由或標題(#1145)。
enum SettingsRoute: Hashable {
    /// 新增主機引導的各種入口(引導頁本身,不含其他設定頁)。
    var isHostGuide: Bool {
        switch self {
        case .addHost, .importGuide, .pairGuide: true
        default: false
        }
    }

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
    case connectionMethods(UUID)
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
    /// Agent 子頁(#854、#1265):這台主機的每種 Agent,就地展開常用、用量讀取、進階(沒有第 4 層詳細頁)。
    case agents(HostSelection)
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

    /// 路由所屬的主機 id(範例主機與沒有主機的頁面是 `nil`)。
    var hostID: UUID? {
        switch self {
        case .host(.host(let id)), .loginShell(.host(let id)), .notifications(.host(let id)), .agents(.host(let id)),
            .pairGuide(let id), .connectionMethods(let id), .share(let id),
            .hostServiceUpdate(let id), .hostServiceInstall(let id), .hostService(let id), .pairedDevices(let id),
            .hostName(let id), .appearance(let id), .advanced(let id):
            id
        case .host(.demo), .loginShell(.demo), .notifications(.demo), .agents(.demo), .addHost, .importGuide, .relayImport, .importFailed,
            .allUsage, .account, .plus, .pushDevices, .signInMethods, .signInDevices, .accountEntry,
            .generalNotifications, .liveActivity, .generalAppearance, .chatAndInput, .appLock, .demoMode, .support, .about:
            nil
        }
    }

    /// 路由所屬的主機(範例主機也算);沒有主機的頁面是 `nil`。
    var hostSelection: HostSelection? {
        switch self {
        case .host(let selection), .loginShell(let selection), .notifications(let selection), .agents(let selection):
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

    /// 目前畫面上的新增主機引導(由引導畫面登記;弱參照,畫面離開後自然失效)。
    weak var activeGuide: AddHostGuideModel?
    /// 引導進行中收到外部連結、等使用者決定是否放棄引導時,連結要換成的路徑(F10、#1163)。
    var pendingExternalEntry: [SettingsRoute]?

    /// 路徑停在新增主機引導(含匯入、配對引導)而且使用者已填了東西。
    var isGuideInProgress: Bool {
        guard let last = path.last, last.isHostGuide else { return false }
        return activeGuide?.hasProgress == true
    }

    /// 外部連結(`purrdr://pair`、`purrdr://host`)要開引導:引導進行中先問,沒進度就照原行為換路徑。
    func openExternalImport(_ route: [SettingsRoute]) {
        if isGuideInProgress {
            pendingExternalEntry = route
        } else {
            path = route
        }
    }

    /// 使用者選放棄目前引導、開連結。
    func acceptExternalEntry() {
        guard let route = pendingExternalEntry else { return }
        pendingExternalEntry = nil
        path = route
    }

    /// 使用者選繼續目前引導:連結丟掉。
    func keepGuideAgainstExternalEntry() {
        pendingExternalEntry = nil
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

    /// 從外部(主機服務通知)開那台主機的「主機服務」子頁:換掉原本推入的畫面,返回回到主機詳細頁(#1146、ADR-0029)。
    func openHostService(of id: UUID) {
        path = [.host(.host(id)), .hostService(id)]
    }

    /// 從用量頁空狀態或聊天用量面板開某台主機的 Agent 頁(#1267、ADR-0029):換成 [主機詳細頁, Agent],返回回到主機頁,深度 3。
    func openAgents(of id: UUID) {
        path = [.host(.host(id)), .agents(.host(id))]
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

    /// 開 Purrdr Plus 頁(`purrdr://plus`,ADR-0030):換成只有 Plus 頁的路徑,返回回設定根頁。
    func openPlus() {
        path = [.plus]
    }

    /// 存好或配對完成:退回上一層(從主機詳細頁進來就回到那台主機,#1145)。沒有上一層時什麼也不做。
    func finishCurrentPage() {
        if !path.isEmpty { path.removeLast() }
    }

    /// 主機被移除(例如另一台裝置同步刪掉)時,把那台主機的子頁連同之後的畫面一起退回(#1145)。
    /// 範例主機與沒有主機的頁不受影響。
    func pruneMissingHosts(existing: Set<UUID>) {
        guard let index = path.firstIndex(where: { route in route.hostID.map { !existing.contains($0) } ?? false }) else { return }
        path = Array(path.prefix(index))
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


/// 「hasPlus 由 false 變 true 時,要不要把 Plus 頁收回」的判斷(從 `SettingsTab` 的 onChange 抽出,可單測)。
/// 只有這支裝置做過購買或恢復購買才收回:冷啟動時 Plus 狀態非同步讀回也是 false 變 true,
/// 那不是剛開通,不能收掉 `purrdr://plus` 剛開的 Plus 頁(訂閱管理入口在那裡,App Store 3.1.2)。
struct PlusActivationTracker: Equatable {
    private(set) var workSeen = false

    /// `plus?.isWorking` 改變。開始做事就記下;做完(含失敗、取消)仍沒有 Plus 就重設,
    /// 免得之後讀回訂閱被當成剛開通。
    mutating func workChanged(isWorking: Bool, hasPlus: Bool) {
        if isWorking {
            workSeen = true
        } else if !hasPlus {
            workSeen = false
        }
    }

    /// `hasPlus` 改變。回傳是否該收回 Plus 頁;不論結果都重設。
    mutating func hasPlusChanged(from previous: Bool, to current: Bool) -> Bool {
        defer { workSeen = false }
        return !previous && current && workSeen
    }
}
