import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDemo
import PurrdrFeatures
import PurrdrNotificationContent
import PurrdrSSH
import SwiftUI

/// 啟動環境交出的同一組依賴(#565、spec #555)。
///
/// 正式(`ProductionEnvironment`)與 UI 測試(`UITestingEnvironment`)各一個 adapter,都回傳這個型別;
/// 欄位一律沒有預設值,adapter 漏給任何一項都會編譯失敗。`AppAssembly` 只負責把這組依賴接成畫面 model,
/// 不再有「if uiTesting」分支;app 入口(`PurrdrApp`)只做連接。
struct LaunchEnvironment {
    /// UI 測試與畫面用的開關,以環境值注入畫面。
    struct ViewFlags {
        var allowsTestingLinks: Bool
        var usesTestingSignIn: Bool
        var tracksReadingDrift: Bool
        var hidesOtherAgentsWaiting: Bool
        var reportsAnimations: Bool
    }

    /// 平台輸入來源(掃描、相簿、影片)。
    struct InputSources {
        var pairingCodeScan: PairingCodeScanSource
        var recentPhotos: RecentPhotoSource
        var video: VideoSource
        var fileUpload: FileUploadSource
    }

    /// 推播的平台與存放處。
    struct PushParts {
        var platform: any PushPlatform
        var store: any PushPairingStore
        var loadDevice: @MainActor () throws -> PushDeviceIdentity
        var hostNames: (any PushHostNameSharing)?
        /// 撤銷失敗待重送的推播配對(#691);正式版存 Keychain。
        var pendingRevocations: any PendingPushRevocations = InMemoryPendingPushRevocations()
        /// UI 測試的全域測試通知替身;正式沒有。
        var testSender: (any PushTestNotificationSending)?
    }

    /// 即時動態與桌面小工具(#763)的系統接點:正式是 ActivityKit／WidgetKit 與 App Group,UI 測試是不做事的替身。
    struct LiveActivityParts {
        var controller: any LiveActivityControlling
        var snapshot: any LiveActivitySnapshotSharing
        var widgets: any WidgetReloading
        /// 使用者選的即時動態聊天的存放處(#1228):正式存 UserDefaults,UI 測試在記憶體(且視為已看過說明提示,免得擋住列表)。
        var choices: any LiveActivityChoiceStoring
    }

    var disablesAnimations: Bool
    /// 聊天列「未看過的動態」記錄的存放處:正式存 UserDefaults(本機、不同步),UI 測試在記憶體。
    var chatSeenStore: any ChatSeenStoring
    /// 離線內容(#1724):與 `makeHosts` 交給主機的對話快取是同一份。
    var offlineContent: OfflineContentModel
    var memberSession: MemberSession
    /// 帳號頁的中繼服務清單(#1311、#1329):正式有,UI 測試只在 `-uiTestingRelayMode` 有(不連 Cloudflare)。
    var relayBinding: RelayBindingModel?
    /// 權杖到期提醒(#1313、#1329):正式有,UI 測試沒有(不查 Cloudflare、不排通知)。
    var relayTokenExpiry: RelayTokenExpiryModel?
    var partition: MemberPartition
    var deviceOwner: any DeviceOwnerAuthenticating
    var plusStore: any PlusStore
    /// Purrdr Plus 編譯開關(#676):正式讀 Info.plist,UI 測試由 `-uiTestingPlusOff` 決定。
    var plusAvailability: PlusAvailability
    var push: PushParts
    /// 主機清單的依賴(要推播服務,所以是工廠)。
    /// 流量計量由 AppAssembly 先建好交進來:憑證模組的撤銷連線也要記流量。
    var makeHosts: @MainActor (PushService, TrafficMeter) -> HostsDependencies
    /// 啟動時是否已在 Demo 模式(#741):正式一律否(app 重新啟動回到非 Demo,不記錄);UI 測試依旗標。
    var startsInDemoMode: Bool
    var trafficStore: any TrafficStore
    var relayUsageStore: any RelayUsageStore
    /// 流量計量建好後的種子資料(UI 測試);正式沒有。
    var seedTraffic: (@MainActor (TrafficMeter) -> Void)?
    var liveActivity: LiveActivityParts
    var reviewPrompt: ReviewPrompt
    var hostSyncStore: any HostSyncStore
    var hitchLog: DiagnosticLogFile
    /// 診斷事件(#688):連線、網路切換、回前景決策、會員流程;正式寫進 `hitchLog`(受「操作記錄」開關控制),UI 測試不記。
    var diagnosticEvents: DiagnosticEvents
    /// 啟動提示「上次 Purrdr 意外關閉」的已提示狀態(#632)。
    var crashNoticeStore: any CrashNoticeStoring
    /// UI 測試:預放一筆閃退記錄(#632)。
    var recordsUITestingCrash: Bool
    /// 是否訂閱 MetricKit 每日摘要(只在真實啟動)。
    var subscribesToMetricKit: Bool
    var welcomeStore: any WelcomeStore
    var inputSources: InputSources
    var viewFlags: ViewFlags
    var appLock: AppLock
}

/// Demo 的示範主機(#34,App Review 也看得到):「Studio Mac」(內容同 Demo 主機)與一律連不上的「Build Box」,
/// 演出多主機合併列表與連線中斷。只在 Demo 主機出現在列表時出現,不是已存主機。
/// Demo 主機有示範的對話來源時(只有 UI 測試),Studio Mac 沒有:兩台主機、一台沒有對應的工具(#1741)。
@MainActor
enum DemoCompanions {
    static func make(_ demo: DemoHost) -> [DemoCompanionHost] {
        let studio = demo.agentSource == nil ? demo : DemoHost()
        return [
            DemoCompanionHost(
                id: UUID(uuidString: "DE300000-0000-4000-8000-000000000001")!, name: "Studio Mac", icon: .macMini, channel: studio,
                hostService: DemoHostServiceTransport(host: studio)),
            DemoCompanionHost(
                id: UUID(uuidString: "DE300000-0000-4000-8000-000000000002")!, name: "Build Box", icon: .rack,
                channel: DemoUnreachableChannel(), hostService: DemoUnreachableHostServiceTransport()),
        ]
    }
}

extension LaunchConfiguration.DemoScenario {
    /// 對應 Demo 主機的情境(Features 不 import Demo,所以對應留在 app)。
    var demoHostScenario: DemoHost.Scenario {
        switch self {
        case .standard: .standard
        case .tailscaleCheck: .tailscaleCheck(completesAfter: nil)
        case .transcriptPending: .transcriptPending
        case .deviceApproval: .deviceApproval
        case .deviceApprovalMany: .deviceApprovalMany
        case .deviceApprovalLater: .deviceApprovalLater(after: .seconds(1))
        case .codexRequests: .codexRequests
        case .herdrMissing: .herdrMissing
        case .herdrSetupFails: .herdrSetupFails
        case .herdrOutdated: .herdrOutdated
        case .herdrOutdatedByPackageManager: .herdrOutdatedByPackageManager
        case .backgroundAgents: .backgroundAgents
        case .branch: .branch
        case .largeOutputOnPrompt: .largeOutputOnPrompt
        case .toolBurst: .toolBurst(after: .seconds(20))
        case .agentFiles: .agentFiles
        case .sentImages: .sentImages
        case .antigravity: .antigravity
        case .longToolOutput: .longToolOutput
        case .needsYouWithStatusBanner: .needsYouWithStatusBanner(after: .seconds(3))
        case .needsYouLater: .needsYouLater(after: .seconds(3))
        case .goesOffline: .goesOffline(after: .seconds(1))
        }
    }
}
