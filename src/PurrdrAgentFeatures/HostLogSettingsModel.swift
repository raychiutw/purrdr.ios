import Foundation
import Observation
import PurrdrCore

/// 主機首頁的事件日誌與 Claude Code hook 設定(#784):用量、保存期限、清除與單獨關閉 hook;關閉與清除要先確認，唯讀裝置不能改。
@MainActor
@Observable
public final class HostLogSettingsModel {
    /// 日誌區塊的內容。
    public enum Content: Equatable, Sendable {
        case loading
        case loaded(JournalState)
        /// 主機服務太舊，沒有這些功能。
        case needsNewerHostService
        case failed(DisplayedError)
    }

    /// 等使用者確認的動作。
    public enum Confirmation: Equatable, Sendable {
        case clearJournal
        case turnOffJournal
        case turnOffHook
    }

    public private(set) var content: Content = .loading
    /// 讀不到時是 `nil`(主機沒有 hook 功能或讀取失敗)。
    public private(set) var hooks: ClaudeHooksState?
    public private(set) var isReadOnly = false
    public private(set) var pendingConfirmation: Confirmation?
    public private(set) var isWorking = false
    /// 改設定失敗的說明。
    public private(set) var actionError: DisplayedError?

    private let connection: any HostConnection & HostLogManaging

    public init(connection: any HostConnection & HostLogManaging) {
        self.connection = connection
    }

    public var canChange: Bool { false }

    public func refresh() async {}

    public func chooseRetention(_ retention: JournalRetention) async {}

    public func requestClear() {}

    public func requestTurnOffHook() {}

    public func confirm() async {}

    public func cancelConfirmation() {}
}
