import Foundation

/// 所有啟動旗標的單一清單(#698):app 端的 `LaunchConfiguration` 與 UI 測試的 `launchUITesting(flags:)` 共用這個列舉,
/// 拼錯旗標在編譯時就會被抓到。UI 測試以符號連結(`tests/PurrdrUITests/LaunchFlag.swift`)編進同一份檔案,
/// 所以這個檔案只能依賴 Foundation。
///
/// 新增旗標一定要有 UI 測試使用(`LaunchFlagUsageTests` 守門);沒有測試使用的旗標就不該存在。
public enum LaunchFlag: String, CaseIterable, Sendable {
    case demoAgentFiles = "-demoAgentFiles"
    case demoAntigravity = "-demoAntigravity"
    case demoCodexRequests = "-demoCodexRequests"
    case demoAgentSources = "-demoAgentSources"
    /// 同上,來源沒有啟動、需要重新連接、版本不支援(#1603)。
    case demoAgentSourceNotPaired = "-demoAgentSourceNotPaired"
    case demoAgentSourceNotRunning = "-demoAgentSourceNotRunning"
    case demoAgentSourceReconnect = "-demoAgentSourceReconnect"
    case demoAgentSourceUnsupported = "-demoAgentSourceUnsupported"
    case demoBackgroundAgents = "-demoBackgroundAgents"
    case demoBranch = "-demoBranch"
    case demoCompanions = "-demoCompanions"
    case demoDeviceApproval = "-demoDeviceApproval"
    case demoDeviceApprovalLater = "-demoDeviceApprovalLater"
    case demoDeviceApprovalMany = "-demoDeviceApprovalMany"
    case demoGoesOffline = "-demoGoesOffline"
    /// 主機沒有 herdr(#1580):按「幫我安裝」會成功。
    case demoHerdrMissing = "-demoHerdrMissing"
    /// 同上,第一次安裝失敗、再試一次成功。
    case demoHerdrSetupFails = "-demoHerdrSetupFails"
    /// herdr 太舊(#1733):主機可以代為更新。
    case demoHerdrOutdated = "-demoHerdrOutdated"
    /// 同上,由 Homebrew 安裝,只能在主機上自己更新。
    case demoHerdrOutdatedByPackageManager = "-demoHerdrOutdatedByPackageManager"
    case demoLargeOutputOnPrompt = "-demoLargeOutputOnPrompt"
    case demoLongToolOutput = "-demoLongToolOutput"
    case demoFailover = "-demoFailover"
    case demoNeedsYouLater = "-demoNeedsYouLater"
    case demoNeedsYouWithStatusBanner = "-demoNeedsYouWithStatusBanner"
    case demoOutdatedHostService = "-demoOutdatedHostService"
    case demoSentImages = "-demoSentImages"
    case demoTailscaleCheck = "-demoTailscaleCheck"
    case demoToolBurst = "-demoToolBurst"
    case demoTranscriptPending = "-demoTranscriptPending"
    case seedDataUsage = "-seedDataUsage"
    /// 上次開著的聊天在連不上的 Build Box(配 `seedUnreachableHost`):冷啟動直接回到它。
    case seedLastChat = "-seedLastChat"
    case seedHost = "-seedHost"
    case seedPairedHTTPSHost = "-seedPairedHTTPSHost"
    case seedUnpairedHTTPSHost = "-seedUnpairedHTTPSHost"
    case seedUnreachableHost = "-seedUnreachableHost"
    case selectDemo = "-selectDemo"
    case showOtherAgentsWaiting = "-showOtherAgentsWaiting"
    case showWelcome = "-showWelcome"
    case uiTesting = "-uiTesting"
    case uiTestingAnimations = "-uiTestingAnimations"
    case uiTestingAnimationReport = "-uiTestingAnimationReport"
    case uiTestingAppLock = "-uiTestingAppLock"
    case uiTestingCameraDenied = "-uiTestingCameraDenied"
    case uiTestingCrashRecord = "-uiTestingCrashRecord"
    case uiTestingFileManagementOff = "-uiTestingFileManagementOff"
    case uiTestingHostKeyPrompt = "-uiTestingHostKeyPrompt"
    case uiTestingLargeImageClipboard = "-uiTestingLargeImageClipboard"
    case uiTestingLinkMerge = "-uiTestingLinkMerge"
    case uiTestingLiveActivityOff = "-uiTestingLiveActivityOff"
    case uiTestingMember = "-uiTestingMember"
    case uiTestingMemberLoading = "-uiTestingMemberLoading"
    case uiTestingNoHosts = "-uiTestingNoHosts"
    case uiTestingNoMember = "-uiTestingNoMember"
    case uiTestingOversizedClipboard = "-uiTestingOversizedClipboard"
    case uiTestingPairingScan = "-uiTestingPairingScan"
    case uiTestingPairingScanAtHome = "-uiTestingPairingScanAtHome"
    case uiTestingPairingScanForBeta = "-uiTestingPairingScanForBeta"
    case uiTestingPlusMember = "-uiTestingPlusMember"
    case uiTestingPlusOff = "-uiTestingPlusOff"
    case uiTestingPushTestFails = "-uiTestingPushTestFails"
    case uiTestingRelayMode = "-uiTestingRelayMode"
    case uiTestingRecentPhotos = "-uiTestingRecentPhotos"
    case uiTestingSimulatedFileUpload = "-uiTestingSimulatedFileUpload"
    case uiTestingSimulatedVideo = "-uiTestingSimulatedVideo"
}
