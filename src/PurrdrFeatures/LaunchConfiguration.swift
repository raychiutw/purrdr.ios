import Foundation

/// 啟動旗標解析後的型別化值(#565、spec #555)。
///
/// 所有 `-uiTesting`、`-demo*`、`-seed*` 旗標只在 app 入口解析一次,往後只傳這個值;Features 不讀 process arguments。
/// 互斥規則(Demo 情境、會員情境)集中在這裡,`LaunchConfigurationTests` 守門。
/// 解析不看 `-uiTesting`(`-demo*` 情境在正式啟動也有效,與先前行為相同);哪些欄位只在 UI 測試生效由環境 adapter 決定。
public struct LaunchConfiguration: Equatable, Sendable {
    /// Demo 主機的情境。旗標互斥:同時帶多個只採用 `priorityOrder` 中的第一個。
    public enum DemoScenario: Equatable, Sendable, CaseIterable {
        case standard
        case tailscaleCheck, transcriptPending
        case largeOutputOnPrompt, toolBurst
        case agentFiles, sentImages, antigravity
        /// 工具輸出被摘錄截斷(#901):ledger 的對話有一則很長的輸出,展開後可「讀取全文」(Demo 主機分頁回傳)。
        case longToolOutput
        case needsYouWithStatusBanner, needsYouLater
        case goesOffline
        /// Agent 整合沒裝(#828):weather-app 的 Claude Code 整合沒裝,聊天沒有 session,顯示「需要安裝整合」卡片。
        /// 新裝置核准(#904):有一支新裝置「示範 iPad」在等這台 Demo 主機核准,驗證碼 `DemoDeviceApproval.code`。
        case deviceApproval
        /// 新裝置核准(#1117):「示範 iPad」與「示範 iPhone」兩支同時在等(多筆待核准請求)。
        case deviceApprovalMany
        case deviceApprovalLater
        /// Codex 手機核准與提問(#1048):notes(Codex,`w3:p1`)一開始有一張 Bash 核准卡,答了之後接著一張提問卡;
        /// 拒絕並附理由時主機回報理由沒送到 Codex。
        case codexRequests
        /// 停止(#1577):ledger 的 Claude Code「工作中」但主回合沒在跑、只剩背景子代理;第一次停子代理沒停成。
        /// 主機沒有 herdr(#1580):安裝成功／第一次失敗。
        case herdrMissing, herdrSetupFails
        /// herdr 太舊(#1733):主機可以代為更新,或只能在主機上自己更新。
        case herdrOutdated, herdrOutdatedByPackageManager
        case backgroundAgents
        /// `/branch`(#1577):對 ledger 送出第一則訊息時,Pane 換成分支的 session。
        case branch

        /// 優先順序(前面的贏);`standard` 不在內。
        public static let priorityOrder: [DemoScenario] = [
            .tailscaleCheck, .transcriptPending, .largeOutputOnPrompt, .toolBurst, .agentFiles, .sentImages, .antigravity, .longToolOutput,
            .needsYouWithStatusBanner, .needsYouLater, .goesOffline,
            .deviceApproval, .deviceApprovalMany, .deviceApprovalLater, .codexRequests,
            .backgroundAgents, .branch, .herdrMissing, .herdrSetupFails,
            .herdrOutdated, .herdrOutdatedByPackageManager,
        ]

        /// 對應的啟動旗標;`standard` 沒有。
        public var flag: LaunchFlag? {
            switch self {
            case .standard: nil
            case .tailscaleCheck: .demoTailscaleCheck
            case .transcriptPending: .demoTranscriptPending
            case .largeOutputOnPrompt: .demoLargeOutputOnPrompt
            case .toolBurst: .demoToolBurst
            case .agentFiles: .demoAgentFiles
            case .sentImages: .demoSentImages
            case .antigravity: .demoAntigravity
            case .longToolOutput: .demoLongToolOutput
            case .needsYouWithStatusBanner: .demoNeedsYouWithStatusBanner
            case .needsYouLater: .demoNeedsYouLater
            case .goesOffline: .demoGoesOffline
            case .deviceApproval: .demoDeviceApproval
            case .deviceApprovalMany: .demoDeviceApprovalMany
            case .deviceApprovalLater: .demoDeviceApprovalLater
            case .codexRequests: .demoCodexRequests
            case .herdrMissing: .demoHerdrMissing
            case .herdrSetupFails: .demoHerdrSetupFails
            case .herdrOutdated: .demoHerdrOutdated
            case .herdrOutdatedByPackageManager: .demoHerdrOutdatedByPackageManager
            case .backgroundAgents: .demoBackgroundAgents
            case .branch: .demoBranch
            }
        }
    }

    /// UI 測試的會員情境(假後台)。`loading` 最優先,其餘照 `init(arguments:)` 的順序。
    public enum MemberScenario: Equatable, Sendable {
        case none
        /// 後台一直沒回應(#496)。
        case loading
        case plus
        case linkMerge
        case member
        /// 沒登入,且這個帳號沒有會員(#453)。
        case noMember

        /// 這個情境改用 app 的假後台(`UITestingBackendTransport`)而不是 `loading` 的專用替身。
        public var usesFakeBackend: Bool {
            switch self {
            case .none, .loading: false
            default: true
            }
        }
    }

    /// 已存主機旗標(可並存)。
    public struct SeededHosts: OptionSet, Equatable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// `-seedHost`:Studio Mac。
        public static let studioMac = SeededHosts(rawValue: 1 << 0)
        /// `-seedUnreachableHost`:連不上的 Build Box。
        public static let buildBox = SeededHosts(rawValue: 1 << 1)
        /// `-seedUnpairedHTTPSHost`
        public static let unpairedHTTPS = SeededHosts(rawValue: 1 << 2)
        /// `-seedPairedHTTPSHost`
        public static let pairedHTTPS = SeededHosts(rawValue: 1 << 3)
        /// `-demoFailover`(#1271):兩組連線方式的主機,第一組(SSH)一律連不上、第二組(HTTPS)正常,自動備援開著。
        public static let failoverBox = SeededHosts(rawValue: 1 << 4)
    }

    public enum PairingScan: Equatable, Sendable { case camera, simulated, simulatedAtHome, simulatedForBeta, cameraDenied }
    public enum RecentPhotos: Equatable, Sendable { case denied, few }

    /// `-uiTesting`:只用 Demo 主機、記憶體存放、不連網路。
    public let isUITesting: Bool
    /// UI 測試時關掉動畫(帶 `-uiTestingAnimations` 保留)。
    public let disablesAnimations: Bool
    public let demoScenario: DemoScenario
    public let seededHosts: SeededHosts
    public let member: MemberScenario
    public let pairingScan: PairingScan
    public let recentPhotos: RecentPhotos
    public let showsDemoCompanions: Bool
    public let selectsDemo: Bool
    /// Demo 主機的其他對話來源處於哪個狀態(#1601、#1603;正式 Demo 模式一律已連接)。`nil` 是沒設定。
    public enum DemoAgentSource: Equatable, Sendable { case connected, notRunning, reconnectRequired, unsupportedVersion, notPaired }
    public let demoAgentSource: DemoAgentSource?
    /// 啟動時就在 Demo 模式(#741):`-selectDemo` 一定在(可同時種真實主機,測退出落點);沒有種主機、也沒帶
    /// `-uiTestingNoHosts` 時預設在(多數 UI 測試靠範例主機);其餘是已存主機的情境、不在 Demo。
    public let startsInDemoMode: Bool
    public let hostServiceIsOutdated: Bool
    public let hasNoHosts: Bool
    public let seedsDataUsage: Bool
    /// `-seedLastChat`:上次開著的聊天在連不上的 Build Box。
    public let seedsLastChat: Bool
    public let showsWelcome: Bool
    public let simulatesVideo: Bool
    /// `-uiTestingSimulatedFileUpload`:檔案 tab 的「上傳檔案」不開文件挑選器,直接上傳一個與家目錄已有項目同名的檔案(#626)。
    public let simulatesFileUpload: Bool
    /// `-uiTestingOversizedClipboard`:剪貼簿先放一段超過終端機貼上上限的文字(#626)。
    public let seedsOversizedClipboard: Bool
    /// `-uiTestingLargeImageClipboard`:剪貼簿先放一張 12MP 的大照片(JPEG 原始資料),貼上圖片走原始資料、不卡畫面(#687)。
    public let seedsLargeImageClipboard: Bool
    /// `-uiTestingHostKeyPrompt`:還沒有 host key pin 的 SSH 主機第一次連線時出示未信任的 host key,走到「信任這台主機?」(#613)。
    public let promptsHostKey: Bool
    public let appLockEnabled: Bool
    /// `-showOtherAgentsWaiting`(需 `-uiTesting`):顯示聊天底部「另有 N 個 Agent 等你」列(#893)。UI 測試預設隱藏——
    /// Demo 的 weather-app 一直在等核准,這列會把每個 ledger 聊天往上推、擠掉第一則訊息。
    public let revealsOtherAgentsWaiting: Bool
    /// UI 測試且沒帶 `-showOtherAgentsWaiting` 時隱藏那一列;正式環境一律顯示。
    public var hidesOtherAgentsWaiting: Bool { isUITesting && !revealsOtherAgentsWaiting }
    public let pushTestFails: Bool
    /// 預放一筆「上次異常結束」的閃退記錄(#632)。
    public let recordsUITestingCrash: Bool
    /// `-uiTestingPlusOff`:模擬上架版(Purrdr Plus 編譯開關關閉,#676)。與會員情境互不影響;預設(沒帶)是 Debug 的開啟。
    public let disablesPlus: Bool
    /// `-uiTestingFileManagementOff`:檔案管理開關維持預設關(#1251,UI 測試預設視為已開啟);要有 `-uiTesting`。
    public let fileManagementStartsOff: Bool
    /// `-uiTestingLiveActivityOff`:模擬使用者在 iPhone 設定關掉即時動態(#987);要有 `-uiTesting`。
    public let disablesLiveActivity: Bool
    /// `-uiTestingAnimationReport`:放一個看得到殘留圖層動畫的診斷元素(#1713,只在 Debug 版);要有 `-uiTesting`。
    public let reportsAnimations: Bool
    /// `-uiTestingRelayMode`:假後台的會員已綁定 Cloudflare 帳號、中繼配對與啟用用假的(不連網路),配對碼 `K7QM-2XPA` 核准、`DENY-0001` 被拒(#1098);要有 `-uiTesting`。
    public let enablesRelayMode: Bool
    /// 登入頁用測試登入(只看原始旗標,不受會員情境優先順序影響)。
    public let usesTestingSignIn: Bool

    /// UI 測試時聊天列表量測閱讀位移(驗收用;Release 沒有這個量測)。
    public var tracksReadingDrift: Bool { isUITesting }

    public init(arguments: [String]) {
        let set = Set(arguments)
        func has(_ flag: LaunchFlag) -> Bool { set.contains(flag.rawValue) }
        isUITesting = has(.uiTesting)
        disablesAnimations = isUITesting && !has(.uiTestingAnimations)
        demoScenario = DemoScenario.priorityOrder.first { $0.flag.map(has) ?? false } ?? .standard

        var seeded: SeededHosts = []
        if has(.seedHost) { seeded.insert(.studioMac) }
        if has(.seedUnreachableHost) { seeded.insert(.buildBox) }
        if has(.seedUnpairedHTTPSHost) { seeded.insert(.unpairedHTTPS) }
        if has(.seedPairedHTTPSHost) { seeded.insert(.pairedHTTPS) }
        if has(.demoFailover) { seeded.insert(.failoverBox) }
        seededHosts = seeded

        // 優先順序與先前 `makeMemberSession`／`uiTestingMemberBackend` 的判斷順序相同。
        if has(.uiTestingMemberLoading) { member = .loading }
        else if has(.uiTestingPlusMember) { member = .plus }
        else if has(.uiTestingLinkMerge) { member = .linkMerge }
        else if has(.uiTestingMember) { member = .member }
        else if has(.uiTestingNoMember) { member = .noMember }
        else { member = .none }

        pairingScan = has(.uiTestingCameraDenied)
            ? .cameraDenied : has(.uiTestingPairingScan) ? .simulated : has(.uiTestingPairingScanAtHome) ? .simulatedAtHome
            : has(.uiTestingPairingScanForBeta) ? .simulatedForBeta : .camera
        recentPhotos = has(.uiTestingRecentPhotos) ? .few : .denied
        showsDemoCompanions = has(.demoCompanions)
        selectsDemo = has(.selectDemo)
        demoAgentSource = has(.demoAgentSourceNotPaired)
            ? .notPaired : has(.demoAgentSourceNotRunning)
            ? .notRunning : has(.demoAgentSourceReconnect)
            ? .reconnectRequired : has(.demoAgentSourceUnsupported)
            ? .unsupportedVersion : has(.demoAgentSources) ? .connected : nil
        hostServiceIsOutdated = has(.demoOutdatedHostService)
        hasNoHosts = has(.uiTestingNoHosts)
        startsInDemoMode = has(.selectDemo) || (!has(.uiTestingNoHosts) && seeded.isEmpty)
        seedsDataUsage = has(.seedDataUsage)
        seedsLastChat = has(.seedLastChat)
        showsWelcome = has(.showWelcome)
        simulatesVideo = has(.uiTestingSimulatedVideo)
        simulatesFileUpload = has(.uiTestingSimulatedFileUpload)
        seedsOversizedClipboard = isUITesting && has(.uiTestingOversizedClipboard)
        seedsLargeImageClipboard = isUITesting && has(.uiTestingLargeImageClipboard)
        promptsHostKey = has(.uiTestingHostKeyPrompt)
        appLockEnabled = has(.uiTestingAppLock)
        revealsOtherAgentsWaiting = isUITesting && has(.showOtherAgentsWaiting)
        pushTestFails = has(.uiTestingPushTestFails)
        recordsUITestingCrash = isUITesting && has(.uiTestingCrashRecord)
        disablesPlus = isUITesting && has(.uiTestingPlusOff)
        fileManagementStartsOff = isUITesting && has(.uiTestingFileManagementOff)
        disablesLiveActivity = isUITesting && has(.uiTestingLiveActivityOff)
        reportsAnimations = isUITesting && has(.uiTestingAnimationReport)
        enablesRelayMode = isUITesting && has(.uiTestingRelayMode)
        usesTestingSignIn = isUITesting
            && (has(.uiTestingNoMember) || has(.uiTestingLinkMerge))
    }
}
