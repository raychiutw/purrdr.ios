import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 設定 tab 內 push 的畫面(ADR-0025):單一路徑模型;「返回」的唯一真相是 NavigationStack 的 path,不另養父路由或標題(#1145)。
enum SettingsRoute: Hashable {
    /// 新增主機引導的各種入口(引導頁本身,不含其他設定頁)。
    var isHostGuide: Bool {
        switch self {
        case .addHost, .importGuide: true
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
    /// 連線設定:連線方式、位址、登入、配對碼、測試連線。
    case connectionMethods(UUID)
    /// 編輯單組連線(#1375、ADR-0025 補遺:設定第 4 層):從連線方式頁推入,只放這一組的欄位;帶主機 id 與那一組的 `ConnectionID`。
    case connectionEdit(UUID, ConnectionID)
    /// 所有主機用量頁(#794、ADR-0023):直接在設定底下。
    case allUsage
    /// 帳號頁(#852):只有已登入版;沒登入時登入／加入是 sheet(`SettingsFlow.isSignInPresented`,#1263)。直接在設定底下。
    case account
    /// Purrdr Plus 頁(帳號頁的一列)。
    case plus
    /// 通知裝置頁(帳號頁的一列)。
    case pushDevices
    /// 登入與裝置頁(帳號頁的一列,#1266):登入方式與已登入裝置併成一頁。
    case signInAndDevices
    /// 主機通知子頁(#854):開關、通知種類、測試通知。
    case notifications(HostSelection)
    /// 主機服務子頁(#855、P12):版本、自動更新、怎麼更新(就地展開)、已配對裝置(就地列出);安裝／更新是 sheet,沒有更深一層。
    case hostService(UUID)
    /// 更新 herdr 頁(#1492):herdr 太舊時從主機頁「ADE」列進入;SSH 主機可由 Purrdr 更新,HTTPS 主機顯示主機上的指令。
    case herdrUpdate(UUID)
    /// 一個對話來源的處理步驟頁(#1603):帶主機與主機給的來源識別碼。
    case ade(HostSelection, String)
    /// 名稱與外觀頁(#855、#1272):主機名稱、圖示、主題色。
    case nameAndAppearance(UUID)
    /// 一般設定:即時動態的狀態與「重新顯示」(#987)。
    case liveActivity
    /// 一般設定:中繼服務(purrdr.host#329):部署、更新、移除;不需要登入。
    case relayServices
    /// 一台主機的中繼用量(中繼服務頁的一列):長條圖、今天的數字、清除。
    case relayUsage(UUID)
    /// 一般設定:離線內容的用量、清除與開關(#1724)。
    case offlineContent
    /// 一般設定:Demo 模式(#853)。
    case demoMode
    /// 支援:歡迎頁、評分、聯絡、診斷(#853)。
    case support
    /// 關於:版本、隱私權政策、授權(#853)。
    case about
    /// 第三方授權清單(關於頁的一列,#802、#1272);各套件的授權全文開 sheet,不再多一層。
    case licenses

    /// 路由所屬的主機 id(範例主機與沒有主機的頁面是 `nil`)。
    var hostID: UUID? {
        switch self {
        case .host(.host(let id)), .notifications(.host(let id)), .ade(.host(let id), _),
            .connectionMethods(let id), .connectionEdit(let id, _),
            .hostService(let id), .herdrUpdate(let id),
            .nameAndAppearance(let id), .relayUsage(let id):
            id
        case .host(.demo), .notifications(.demo), .ade(.demo, _), .addHost, .importGuide, .relayImport, .importFailed,
            .allUsage, .account, .plus, .pushDevices, .signInAndDevices,
            .liveActivity, .relayServices, .offlineContent, .demoMode, .support, .about, .licenses:
            nil
        }
    }

    /// 路由所屬的主機(範例主機也算);沒有主機的頁面是 `nil`。
    var hostSelection: HostSelection? {
        switch self {
        case .host(let selection), .notifications(let selection), .ade(let selection, _):
            return selection
        default: return hostID.map { HostSelection.host($0) }
        }
    }
}

/// 設定根頁「一般」區要點進去的分類(#853、#1266):即時動態、Demo 模式各一頁短頁。
/// 通知只從主機頁進;外觀與 App 鎖是根頁的就地控制項,不是分類。
enum GeneralSettingsCategory: Equatable, CaseIterable {
    case liveActivity, relayServices, offlineContent, demoMode

    /// 這個版本有的分類,順序固定;即時動態、中繼服務與 Demo 入口沒有 model 時不列(不留空白頁)。
    static func categories(
        hasLiveActivity: Bool, hasDemo: Bool, hasRelayServices: Bool = false, hasOfflineContent: Bool = false
    ) -> [GeneralSettingsCategory] {
        allCases.filter { category in
            switch category {
            case .liveActivity: hasLiveActivity
            case .demoMode: hasDemo
            case .relayServices: hasRelayServices
            case .offlineContent: hasOfflineContent
            }
        }
    }

    var route: SettingsRoute {
        switch self {
        case .liveActivity: .liveActivity
        case .relayServices: .relayServices
        case .offlineContent: .offlineContent
        case .demoMode: .demoMode
        }
    }

    var systemImage: String {
        switch self {
        case .liveActivity: "platter.filled.bottom.iphone"
        case .relayServices: "antenna.radiowaves.left.and.right"
        case .offlineContent: "internaldrive"
        case .demoMode: "play.circle"
        }
    }

    /// UI 測試識別碼;和子頁內的列(`settings.liveActivity.status` 等)分開。
    var identifier: String {
        switch self {
        case .liveActivity: "settings.nav.liveActivity"
        case .relayServices: "settings.nav.relayServices"
        case .offlineContent: "settings.nav.offlineContent"
        case .demoMode: "settings.nav.demoMode"
        }
    }
}

/// 設定 tab 的導覽與刪除確認(#235、#851)。
@MainActor
@Observable
final class SettingsFlow {
    var path: [SettingsRoute] = [] {
        didSet {
            syncInterruptionTasks()
            cancelGuideIfClosed(wasOpen: Self.hasGuide(oldValue, pairingHost))
        }
    }

    /// 登入／加入的 sheet 開著(#1263、ADR-0030):任務型流程不佔設定堆疊,做完或關閉都回到原頁,path 不動。
    var isSignInPresented = false { didSet { syncInterruptionTasks() } }

    /// 安裝／更新主機服務的 sheet 開著的那台主機(P12、#1264、ADR-0030):任務型流程不佔設定堆疊,做完或關閉都回原頁,path 不動。
    var hostServiceInstallHost: UUID? { didSet { syncInterruptionTasks() } }

    static let signInTask = InterruptionTask("settings.signIn")
    static let hostServiceInstallTask = InterruptionTask("settings.hostServiceInstall")
    static let addHostGuideTask = InterruptionTask("settings.addHostGuide")

    @ObservationIgnored private weak var interruptions: InterruptionCenter?
    @ObservationIgnored private var registeredTasks: Set<InterruptionTask> = []

    private(set) var isTabSelected = true { didSet { syncInterruptionTasks() } }

    func attach(_ center: InterruptionCenter?) {
        if center !== interruptions {
            for task in registeredTasks { interruptions?.endTask(task) }
            registeredTasks = []
            interruptions = center
        }
        syncInterruptionTasks()
    }

    func settingsTabShown(_ selected: Bool) {
        isTabSelected = selected
        if !selected { closeModals() }
    }

    private var activeInterruptionTasks: Set<InterruptionTask> {
        var tasks: Set<InterruptionTask> = []
        if isSignInPresented { tasks.insert(Self.signInTask) }
        if hostServiceInstallHost != nil { tasks.insert(Self.hostServiceInstallTask) }
        if pairingHost != nil || (isTabSelected && path.contains(where: \.isHostGuide)) { tasks.insert(Self.addHostGuideTask) }
        return tasks
    }

    private func syncInterruptionTasks() {
        guard let center = interruptions else { return }
        let desired = activeInterruptionTasks
        for task in registeredTasks.subtracting(desired) { center.endTask(task) }
        for task in desired.subtracting(registeredTasks) { center.beginTask(task) }
        registeredTasks = desired
    }

    /// 開安裝／更新主機服務的 sheet(主機服務頁的按鈕、舊主機第一次自動詢問共用)。
    /// `canInstall` 為假(這台主機沒有安裝器)時不開,免得開出空白 sheet。
    func presentHostServiceInstall(of id: UUID, canInstall: Bool) {
        guard canInstall else { return }
        hostServiceInstallHost = id
    }

    /// 要在主機服務頁展開「怎麼更新」的那台主機:只有舊主機自動詢問帶過來的那一次(使用者收合後離開再回來不重展開)。
    private(set) var updateInstructionsHost: UUID?

    var upgradePromptHost: UUID?

    /// 舊主機自動詢問的分流:有安裝器(SSH)開安裝 sheet、path 不動;HTTPS 與中繼主機到主機服務頁,不能從 app 更新時才展開「怎麼更新」。
    func openUpgradePrompt(_ destination: HostHomeLayout.UpgradePromptDestination, hostID: UUID) {
        switch destination {
        case .install:
            upgradePromptHost = hostID
        case .updateInApp:
            path.append(.hostService(hostID))
        case .updateInstructions:
            updateInstructionsHost = hostID
            path.append(.hostService(hostID))
        }
    }

    /// 主機服務頁出現時問一次:要不要展開「怎麼更新」(用掉就清掉)。
    func consumeUpdateInstructionsExpansion(for id: UUID) -> Bool {
        guard updateInstructionsHost == id else { return false }
        updateInstructionsHost = nil
        return true
    }

    /// 全螢幕開著的登入 Shell(#1266):不在 path 上,所以 tab bar 不用特別隱藏;`nil` 是沒開。
    var loginShell: HostSelection?

    func openLoginShell(_ host: HostSelection) { loginShell = host }

    func closeLoginShell() { loginShell = nil }

    /// 配對引導的 sheet 開著(任務型流程不佔設定堆疊,關閉就回到原頁,path 不動;sheet 內的步驟在它自己的堆疊裡);值是主機 id。
    var pairingHost: UUID? {
        didSet {
            syncInterruptionTasks()
            cancelGuideIfClosed(wasOpen: Self.hasGuide(path, oldValue))
        }
    }

    private static func hasGuide(_ path: [SettingsRoute], _ pairingHost: UUID?) -> Bool {
        pairingHost != nil || path.contains(where: \.isHostGuide)
    }

    /// 引導整個離開畫面(不論停在第幾頁)就是取消:停掉測試、作廢沒存的配對。已存好主機的不動。
    private func cancelGuideIfClosed(wasOpen: Bool) {
        guard wasOpen, !Self.hasGuide(path, pairingHost) else { return }
        cancelActiveGuide()
    }

    private func cancelActiveGuide() {
        guard let activeGuide, activeGuide.savedHost == nil else { return }
        activeGuide.cancel()
    }

    /// 外部導覽(深層連結、推播)要去別處時,先收起全螢幕的登入 Shell 與配對的 sheet(否則它們蓋在新畫面上,使用者看不到導覽結果)。
    func closeModals() {
        loginShell = nil
        pairingHost = nil
        // 安裝主機服務與登入也是 sheet(P12、P10):不收的話會蓋在外部連結帶來的新畫面上。
        hostServiceInstallHost = nil
        isSignInPresented = false
    }

    /// 目前畫面上的新增主機引導(由引導畫面登記;弱參照,畫面離開後自然失效)。
    weak var activeGuide: AddHostGuideModel?
    /// 引導進行中收到外部連結、等使用者決定是否放棄引導時,連結要換成的路徑(F10、#1163)。
    var pendingExternalEntry: [SettingsRoute]?

    /// 路徑停在新增主機引導(含匯入、配對引導)而且使用者已填了東西。
    var isGuideInProgress: Bool {
        guard pairingHost != nil || path.last?.isHostGuide == true else { return false }
        return activeGuide?.hasProgress == true
    }

    /// 外部連結(`purrdr://pair`)要開引導:引導進行中先問,沒進度就照原行為換路徑。
    func openExternalImport(_ route: [SettingsRoute]) {
        if isGuideInProgress {
            pendingExternalEntry = route
        } else {
            closeModals()
            path = route
        }
    }

    /// 使用者選放棄目前引導、開連結。
    func acceptExternalEntry() {
        guard let route = pendingExternalEntry else { return }
        pendingExternalEntry = nil
        cancelActiveGuide()
        closeModals()
        path = route
    }

    /// 使用者選繼續目前引導:連結丟掉。
    func keepGuideAgainstExternalEntry() {
        pendingExternalEntry = nil
    }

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

    /// 要捲到 Agent 區的那台主機:聊天用量面板的「開啟用量讀取」帶來的那一次,主機頁用掉就清掉。
    private(set) var agentsScrollHost: UUID?

    /// 從聊天用量面板開某台主機的詳細頁並捲到 Agent 區(#1267、#1354):Agent 已就地展開在主機頁,不再有 Agent 頁。
    func openAgents(of id: UUID) {
        path = [.host(.host(id))]
        agentsScrollHost = id
    }

    func consumeAgentsScroll(of id: UUID) -> Bool {
        guard agentsScrollHost == id else { return false }
        agentsScrollHost = nil
        return true
    }

    /// 配對引導(主機頁的「Enter Pairing Code」、通知頁與引導最後一頁的「Pair This Host First」):開 sheet(#1266),
    /// 結束或關閉都回到原頁。從新增主機引導(推入頁)開時,把路徑換成那台主機的詳細頁,不讓引導留在底下。
    func openPairing(of id: UUID) {
        if path.last?.isHostGuide == true { path = [.host(.host(id))] }
        pairingHost = id
    }

    // MARK: - 帳號(#852)

    /// 路徑上有沒有帳號頁(離開帳號頁時重設沒登入流程)。
    var isOnAccount: Bool { path.contains(.account) }

    /// 點設定根頁的帳號卡、通知或外部開帳號頁:已登入換成只有帳號頁的路徑;沒登入開登入 sheet(帳號頁只有已登入版)。
    func openAccount(signedOut: Bool) {
        if signedOut {
            requestSignIn()
        } else {
            path = [.account]
        }
    }

    /// 開 Purrdr Plus 頁(`purrdr://plus`,ADR-0030):已登入是 [帳號, Plus],返回依序是帳號、設定根頁;沒登入沒有帳號頁,只有 [Plus]。
    func openPlus(signedOut: Bool) {
        path = signedOut ? [.plus] : [.account, .plus]
    }

    /// 這一頁做完(存好、刪除、配對完成):退回它的上一層(從主機詳細頁進來就回到那台主機,#1145)。這一頁已不在路徑上時什麼也不做。
    func finish(_ page: SettingsRoute) {
        guard let index = path.lastIndex(of: page) else { return }
        path = Array(path.prefix(index))
    }

    /// 某組連線被移除(例如另一台裝置同步刪掉)時,把編輯那一組的頁退回(#1375)。`connections` 是每台主機目前還有的連線識別。
    func pruneMissingConnections(existing connections: [UUID: Set<ConnectionID>]) {
        guard let index = path.firstIndex(where: { route in
            guard case .connectionEdit(let host, let connection) = route else { return false }
            return !(connections[host]?.contains(connection) ?? false)
        }) else { return }
        path = Array(path.prefix(index))
    }

    /// 主機被移除(例如另一台裝置同步刪掉)時,把那台主機的子頁連同之後的畫面一起退回(#1145)。
    /// 範例主機與沒有主機的頁不受影響。
    func pruneMissingHosts(existing: Set<UUID>) {
        if case .host(let id) = loginShell, !existing.contains(id) { loginShell = nil }
        if let id = pairingHost, !existing.contains(id) { pairingHost = nil }
        guard let index = path.firstIndex(where: { route in route.hostID.map { !existing.contains($0) } ?? false }) else { return }
        path = Array(path.prefix(index))
    }

    /// 需要登入的入口(主機頁通知、主機同步、帳號卡):開登入 sheet,不動 path;登入完成或關閉 sheet 都停在原頁。
    func requestSignIn() {
        isSignInPresented = true
    }

    /// 登出後帳號頁沒有內容:把它從路徑拿掉(Plus 頁等其他頁留著)。
    func accountSignedOut() {
        path.removeAll { $0 == .account }
    }

    /// 在帳號頁開通 Purrdr Plus 後:收起 Purrdr Plus 頁回帳號頁(開帳號頁時讀回訂閱不算剛開通)。
    func plusActivated() {
        // 登入 sheet 內開通 Plus 由 sheet 自己走完,不收底下的 Plus 頁。
        guard !isSignInPresented, path.last == .plus else { return }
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
