import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrNotificationContent
import SwiftUI
import UIKit

/// 組裝好的 app 狀態:畫面 model 與環境值。
struct AppRoot {
    let hosts: HostsModel
    let member: MemberModel
    let plus: SubscriptionModel?
    let settings: SettingsModel
    let hostSync: HostSyncModel?
    let welcome: WelcomeModel
    let hitchRecorder: DiagnosticRecorder
    /// 啟動提示「上次 Purrdr 意外關閉」(#632)。
    let crashNotice: CrashNoticeModel
    /// 要活著的訂閱者與監看物件。
    let hitchMetrics: HitchMetricKitSubscriber?
    let trafficMeter: TrafficMeter
    /// 第一個 frame 之後才開:流量存檔與主機名稱對應表的寫入等它(#590)。
    let launchGate: LaunchGate
    let trafficNetwork: TrafficNetworkMonitor
    let appLock: AppLock
    let inputSources: LaunchEnvironment.InputSources
    let viewFlags: LaunchEnvironment.ViewFlags
    let disablesAnimations: Bool
    /// 即時動態與小工具的更新驅動(#763),由 `PurrdrApp` 依整體 scenePhase 驅動。
    let liveActivity: LiveActivityTracker
}

/// 把環境 adapter 交出的依賴(`LaunchEnvironment`)接成畫面 model(#565)。
/// 這裡不判斷正式或 UI 測試:兩個環境的差異都已在 adapter 裡決定。
@MainActor
enum AppAssembly {
    static func assemble(_ environment: LaunchEnvironment) -> AppRoot {
        let launchGate = LaunchGate()
        let session = environment.memberSession
        let localState = MemberLocalState(partition: environment.partition, session: session)
        let owner = environment.deviceOwner
        let confirmOwner: @MainActor @Sendable () async -> Bool = { await owner.confirmsAccountChange() }
        let member = MemberModel(
            session: session,
            google: GoogleSignIn(configuration: GoogleSignIn.Configuration(clientID: BackendConfiguration.googleClientID)),
            localState: localState,
            confirmOwner: confirmOwner,
            ownerVerificationAvailable: { owner.availability().canAuthenticate })
        member.relayBinding = environment.relayBinding
        member.relayTokenExpiry = environment.relayTokenExpiry
        if let relayTokenExpiry = environment.relayTokenExpiry {
            environment.relayBinding?.onUnbound = { await relayTokenExpiry.refresh(for: nil) }
        }
        let push = PushService(
            session: session, platform: environment.push.platform, store: environment.push.store,
            loadDevice: environment.push.loadDevice,
            configuration: PushConfiguration(
                endpoint: PushSettings.endpoint, environment: PushSettings.environment, pluginSource: PushSettings.pluginSource),
            hostNames: environment.push.hostNames,
            pendingRevocations: environment.push.pendingRevocations
        ) {
            // #675:推播只要求登入(不要求 Purrdr Plus);本機有會員快照就算登入,實際失效由後台回應處理。
            ((try? await session.cachedMember()) ?? nil) != nil
        }
        push.launchGate = launchGate
        if let sender = environment.push.testSender { push.testNotifications = sender }

        // 「中繼模式」入口(#1045):只有登入且已綁定 Cloudflare 帳號的會員看得到;未登入、未綁定、綁定還沒讀到都沒有任何中繼入口。
        let hosts = HostsModel(environment.makeHosts(push), relayAvailability: { member.relayModeAvailable })
        hosts.relayMember = {
            if case .signedIn(let signedIn) = member.phase { return signedIn }
            return nil
        }
        // 登入後立刻重連(#1208):中繼主機沒登入時連不上,登入後不必重開 app;同時讀綁定,中繼模式選項才出得來。
        member.onSignedIn = {
            hosts.agentList.retryNow()
            if case .signedIn(let signedIn) = member.phase { Task { await member.relayBinding?.load(for: signedIn) } }
        }
        if environment.startsInDemoMode { hosts.enterDemoMode() }
        environment.relayNotEnabled.handler = { member.reportRelayNotEnabled() }
        hosts.haptics = SystemHaptics()
        hosts.diagnosticEvents = environment.diagnosticEvents
        let trafficMeter = TrafficMeter(store: environment.trafficStore, launchGate: launchGate)
        environment.seedTraffic?(trafficMeter)
        let trafficNetwork = TrafficNetworkMonitor(meter: trafficMeter)
        hosts.trafficMeter = trafficMeter
        hosts.reviewPrompt = environment.reviewPrompt
        if let undoSendSeconds = environment.undoSendSeconds { hosts.undoSendSeconds = undoSendSeconds }
        let hitchRecorder = DiagnosticRecorder(sink: environment.hitchLog, defaults: .standard, system: { HitchSystemState.current() })
        // 新增聊天／續接各步驟與 SSH 關鍵請求的耗時(#635):記錄開著才寫進診斷記錄;計時可能來自任何執行緒。要在載入主機(建立連線)前設定。
        hosts.operationTimings = { timing in Task { @MainActor in hitchRecorder.recordTiming(timing) } }
        // 主機清單(Keychain)在第一個 frame 之後於背景讀(#590),見 `PurrdrApp` 的 `loadInBackground()`。

        // Purrdr Plus 編譯開關(#676):關閉時不建立訂閱與主機同步 model,畫面沿用「nil 就不顯示」。
        let plusModels = environment.plusAvailability.assemble(
            session: session, store: environment.plusStore, confirmOwner: confirmOwner, hosts: hosts,
            hostSyncStore: environment.hostSyncStore)
        let plus = plusModels.plus
        let hostSync = plusModels.hostSync
        // 即時動態與小工具(#763):活動權杖交給推播對帳;只有登入的會員才啟用(登出由 `localState` 結束並清空)。
        // 使用者自己選最多 3 筆聊天(#1228、ADR-0032):選擇存本機、聊天列表的長按選單與設定頁共用同一份。
        let liveActivitySelection = LiveActivitySelection(store: environment.liveActivity.choices)
        hosts.agentList.liveActivity = liveActivitySelection
        hosts.agentList.chatSeen = ChatSeenModel(store: environment.chatSeenStore)
        // 後台只認得有推播配對(開了通知)的已存主機;範例主機(Demo 與示範主機)不是已存主機,不受限。
        liveActivitySelection.isHostEligible = { host in
            guard let id = UUID(uuidString: host), hosts.hosts.contains(where: { $0.id == id }) else { return true }
            return push.store.pairings[host] != nil
        }
        // 舊版後台沒有清單介面:退回自動挑選,不報錯。
        push.onActivityListSupportChange = { liveActivitySelection.usesAutomaticPicking = !$0 }
        let liveActivity = LiveActivityModel(
            controller: environment.liveActivity.controller, snapshot: environment.liveActivity.snapshot,
            widgets: environment.liveActivity.widgets, selection: liveActivitySelection, activityTokenChanged: { push.setActivityToken($0) })
        let liveActivityTracker = LiveActivityTracker(
            merged: hosts.agentList, model: liveActivity, pairings: { push.store.pairings },
            knownHosts: {
                guard hosts.isLoaded else { return nil }
                // 已存的主機,加上列表正在列的主機(Demo 模式的範例主機不是已存主機;Demo 中真實主機被收起來,但還在已存清單裡)。
                return Set(hosts.hosts.map { HostSelection.host($0.id).storedValue } + hosts.agentList.hostFilterOptions.map(\.id.storedValue))
            },
            activityListChanged: { push.setActivityList($0) })
        localState.attach(push: push, hostSync: hostSync, pushModels: { hosts.hostPushes.map(\.model) }, liveActivity: liveActivity)
        var hitchMetrics: HitchMetricKitSubscriber?
        if environment.subscribesToMetricKit {
            CrashExceptionHandler.installAtLaunch(recorder: hitchRecorder)
            let subscriber = HitchMetricKitSubscriber(recorder: hitchRecorder)
            subscriber.start()
            hitchMetrics = subscriber
        }
        // `-uiTestingCrashRecord`:預放一筆「上次異常結束」的閃退記錄(#632)。
        if environment.recordsUITestingCrash { hitchRecorder.recordUITestingCrash() }
        let crashNotice = CrashNoticeModel(recorder: hitchRecorder, store: environment.crashNoticeStore)
        return AppRoot(
            hosts: hosts, member: member, plus: plus, settings: makeSettings(hosts: hosts, hitchRecorder: hitchRecorder),
            hostSync: hostSync, welcome: WelcomeModel(store: environment.welcomeStore),
            hitchRecorder: hitchRecorder, crashNotice: crashNotice, hitchMetrics: hitchMetrics, trafficMeter: trafficMeter, launchGate: launchGate, trafficNetwork: trafficNetwork,
            appLock: environment.appLock, inputSources: environment.inputSources, viewFlags: environment.viewFlags,
            disablesAnimations: environment.disablesAnimations, liveActivity: liveActivityTracker)
    }

    /// 設定頁。偏好存在 `UserDefaults.standard`(輸入列的 `@AppStorage` 讀同一個 key)。
    private static func makeSettings(hosts: HostsModel, hitchRecorder: DiagnosticRecorder) -> SettingsModel {
        let info = Bundle.main.infoDictionary ?? [:]
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let app = AppInfo(
            version: BackendConfiguration.backend.environment.versionLabel(info["CFBundleShortVersionString"] as? String ?? "?"),
            build: info["CFBundleVersion"] as? String ?? "?",
            system: "\(UIDevice.current.systemName) \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
            // 只用裝置種類(model),不用 UIDevice.name:裝置名稱常含使用者本名。
            device: UIDevice.current.model
        )
        return SettingsModel(
            // 主機數只算已存的主機,不含 Demo。
            app: app, hostCount: { hosts.hosts.count }, defaults: .standard,
            platform: SystemPlatformServices(), links: AppStoreConfiguration.settingsLinks, usageDisplay: hosts.usageDisplay,
            hitchRecorder: hitchRecorder
        )
    }
}
