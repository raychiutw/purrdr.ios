import Foundation
import Testing

/// 舊 SSH 假主機 `FakeHost` 的使用守門(#776、#701):新測試用 `InMemoryHostService`(主機服務傳輸)或 `FakeHostConnection`(型別化操作),
/// 只是占位的通道參數用 `InertHostChannel`。底下是還沒遷完的測試檔白名單,**只降不升**:遷完一個就從清單刪掉
/// (`allowlistIsStillNeeded` 會擋住已經不用卻還留在清單裡的項目),新檔案一律不准出現 `FakeHost`。
/// 註解行不算使用。
@Suite("FakeHost 使用守門")
struct FakeHostUsageGuardTests {
    /// 相對於 `tests/` 的路徑。
    static let allowlist: Set<String> = [
        "PurrdrCoreTests/AgentRequestsModelTests.swift",
        "PurrdrCoreTests/AgentsPaneTests.swift",
        "PurrdrCoreTests/DeviceApprovalsModelTests.swift",
        "PurrdrCoreTests/FakeHostTests.swift",
        "PurrdrCoreTests/HostCommandDeadlineTests.swift",
        "PurrdrCoreTests/HostProbeTests.swift",
        "PurrdrCoreTests/HTTPSPaneTerminalTests.swift",
        "PurrdrCoreTests/NewChatExistingWorkspaceTests.swift",
        "PurrdrCoreTests/NewChatLaunchTests.swift",
        "PurrdrCoreTests/OperationTimingTests.swift",
        "PurrdrCoreTests/OtherAgentsWaitingTests.swift",
        "PurrdrCoreTests/PaneReadTests.swift",
        "PurrdrCoreTests/PaneTerminalClientTests.swift",
        "PurrdrCoreTests/PromptDeliveryTests.swift",
        "PurrdrCoreTests/PromptSuggestionTests.swift",
        "PurrdrCoreTests/QuestionCardModelTests.swift",
        "PurrdrCoreTests/RelayEnrollmentTests.swift",
        "PurrdrCoreTests/WakeProbeTests.swift",
        "PurrdrCoreTests/WindowsErrorTextTests.swift",
        "PurrdrCoreTests/WindowsHostChannelTests.swift",
        "PurrdrCoreTests/WindowsHostRecordingTests.swift",
        "PurrdrCoreTests/WindowsHostScriptsTests.swift",
        "PurrdrFeaturesTests/AddHostGuideFailureAndNotificationTests.swift",
        "PurrdrFeaturesTests/AddHostGuideModelTests.swift",
        "PurrdrFeaturesTests/AgentControlSwitcherTests.swift",
        "PurrdrFeaturesTests/AgentListHostFilterTests.swift",
        "PurrdrFeaturesTests/AgentListLiveUpdateTests.swift",
        "PurrdrFeaturesTests/AgentListModelTests.swift",
        "PurrdrFeaturesTests/BackgroundRetentionModelTests.swift",
        "PurrdrFeaturesTests/ConnectionRecoveryTests.swift",
        "PurrdrFeaturesTests/ConversationObservationIgnoredTests.swift",
        "PurrdrFeaturesTests/HostAdaptersTests.swift",
        "PurrdrFeaturesTests/HostConnectionFlowTests.swift",
        "PurrdrFeaturesTests/HostEditorModelTests.swift",
        "PurrdrFeaturesTests/HostEditorOpenSSHTests.swift",
        "PurrdrFeaturesTests/HostIdentityPinRecordingTests.swift",
        "PurrdrFeaturesTests/HostManagementTests.swift",
        "PurrdrFeaturesTests/HostServiceRemovalTests.swift",
        "PurrdrFeaturesTests/HostsModelTests.swift",
        "PurrdrFeaturesTests/HostSyncModelTests.swift",
        "PurrdrFeaturesTests/LoginShellModelTests.swift",
        "PurrdrFeaturesTests/LoginShellServiceModelTests.swift",
        "PurrdrFeaturesTests/MultiHostTests.swift",
        "PurrdrFeaturesTests/NewChatAgentIntegrationTests.swift",
        "PurrdrFeaturesTests/NewChatExistingWorkspaceModelTests.swift",
        "PurrdrFeaturesTests/NewChatModelTests.swift",
        "PurrdrFeaturesTests/NewChatShellTests.swift",
        "PurrdrFeaturesTests/PaneTerminalLeaveAndResumeTests.swift",
        "PurrdrFeaturesTests/PaneTerminalModelTests.swift",
        "PurrdrFeaturesTests/SpacesLayoutTests.swift",
        "PurrdrFeaturesTests/TailscaleCheckModelTests.swift",
        "PurrdrFeaturesTests/TerminalBackToLatestTests.swift",
        "PurrdrFeaturesTests/TerminalFullScreenTests.swift",
        "PurrdrFeaturesTests/TerminalPinchZoomTests.swift",
        "PurrdrFeaturesTests/TerminalStatusBarTests.swift",
        "PurrdrFeaturesTests/UnreadPinnedTests.swift",
        "PurrdrFeaturesTests/WorkspaceActionsModelTests.swift",
        "PurrdrTestSupport/RoutingHost.swift",
    ]

    /// 白名單上限:遷移只會讓它變小。
    static let ceiling: Int = 58

    private static let testsFolder: URL = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// 實際使用 `FakeHost` 的測試檔(不含自己、`FakeHost` 的定義檔與註解行),路徑相對於 `tests/`。
    static func filesUsingFakeHost() throws -> Set<String> {
        let exempt: Set<String> = ["PurrdrFeaturesTests/FakeHostUsageGuardTests.swift", "PurrdrTestSupport/FakeHost.swift"]
        var result: Set<String> = []
        let base: String = testsFolder.standardizedFileURL.path
        let enumerator = FileManager.default.enumerator(at: testsFolder, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let relative: String = String(url.standardizedFileURL.path.dropFirst(base.count + 1))
            if exempt.contains(relative) { continue }
            let text: String = try String(contentsOf: url, encoding: .utf8)
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                let trimmed: Substring = line.drop(while: { $0 == " " || $0 == "\t" })
                if trimmed.hasPrefix("//") { continue }
                if containsFakeHostWord(String(line)) {
                    result.insert(relative)
                    break
                }
            }
        }
        return result
    }

    /// 整字比對 `FakeHost`(`FakeHostConnection` 之類不算)。
    static func containsFakeHostWord(_ line: String) -> Bool {
        let word = "FakeHost"
        var searchStart = line.startIndex
        while let range = line.range(of: word, range: searchStart..<line.endIndex) {
            let before: Character? = range.lowerBound > line.startIndex ? line[line.index(before: range.lowerBound)] : nil
            let after: Character? = range.upperBound < line.endIndex ? line[range.upperBound] : nil
            let beforeIsWord: Bool = before.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false
            let afterIsWord: Bool = after.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false
            if !beforeIsWord && !afterIsWord { return true }
            searchStart = range.upperBound
        }
        return false
    }

    @Test("沒有白名單以外的測試檔使用 FakeHost")
    func noNewUsers() throws {
        let extra: Set<String> = try Self.filesUsingFakeHost().subtracting(Self.allowlist)
        #expect(extra.isEmpty, "不要再用 FakeHost(用 InMemoryHostService、FakeHostConnection 或 InertHostChannel):\(extra.sorted())")
    }

    @Test("白名單上沒有已經遷完的檔案(遷完就從清單刪掉)")
    func allowlistIsStillNeeded() throws {
        let stale: Set<String> = Self.allowlist.subtracting(try Self.filesUsingFakeHost())
        #expect(stale.isEmpty, "已不用 FakeHost,請從白名單刪掉:\(stale.sorted())")
    }

    @Test("白名單只降不升")
    func allowlistNeverGrows() {
        #expect(Self.allowlist.count <= Self.ceiling)
    }

    @Test("整字比對:FakeHostConnection 不算 FakeHost")
    func wordMatching() {
        #expect(Self.containsFakeHostWord("let h = FakeHost()"))
        #expect(!Self.containsFakeHostWord("let h = FakeHostConnection()"))
        #expect(!Self.containsFakeHostWord("let h = InMemoryFakeHost()"))
    }
}
