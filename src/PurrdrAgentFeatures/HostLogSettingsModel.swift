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

    /// 已讀到狀態、不是唯讀裝置、沒有動作進行中。
    public var canChange: Bool {
        guard case .loaded = content else { return false }
        return !isReadOnly && !isWorking
    }

    /// 日誌開著且已讀到:才有東西可清除。
    public var canClear: Bool {
        guard canChange, case .loaded(let state) = content else { return false }
        return state.retention != .off
    }

    /// 有裝 hook 才能關閉。
    public var canTurnOffHook: Bool { canChange && hooks?.isActive == true }

    /// 讀狀態(畫面出現、下拉重新整理)。
    public func refresh() async {
        isReadOnly = (try? await connection.isReadOnlyDevice()) ?? false
        do {
            content = .loaded(try await connection.journalState())
        } catch HostServiceError.hostServiceUpdateRequired {
            content = .needsNewerHostService
            hooks = nil
            return
        } catch {
            content = .failed(DisplayedError(error: error))
        }
        hooks = try? await connection.claudeHooksState()
    }

    /// 選保存期限:關閉要先確認，其餘直接改。
    public func chooseRetention(_ retention: JournalRetention) async {
        guard canChange, case .loaded(let state) = content, state.retention != retention else { return }
        if retention == .off {
            pendingConfirmation = .turnOffJournal
            return
        }
        await perform { [connection] in .journal(try await connection.setJournalRetention(retention)) }
    }

    public func requestClear() {
        guard canClear else { return }
        pendingConfirmation = .clearJournal
    }

    public func requestTurnOffHook() {
        guard canTurnOffHook else { return }
        pendingConfirmation = .turnOffHook
    }

    /// 使用者確認:送出等確認的動作。
    public func confirm() async {
        guard let confirmation = pendingConfirmation else { return }
        pendingConfirmation = nil
        guard canChange else { return }
        switch confirmation {
        case .clearJournal:
            await perform { [connection] in .journal(try await connection.clearJournal()) }
        case .turnOffJournal:
            await perform { [connection] in .journal(try await connection.setJournalRetention(.off)) }
        case .turnOffHook:
            await perform { [connection] in .hooks(try await connection.removeClaudeHooks()) }
        }
    }

    public func cancelConfirmation() {
        pendingConfirmation = nil
    }

    private enum Outcome: Sendable {
        case journal(JournalState)
        case hooks(ClaudeHooksState)
    }

    private func perform(_ action: @Sendable () async throws -> Outcome) async {
        isWorking = true
        actionError = nil
        defer { isWorking = false }
        do {
            switch try await action() {
            case .journal(let state): content = .loaded(state)
            case .hooks(let state): hooks = state
            }
        } catch {
            actionError = DisplayedError(Self.text(for: error), error: error)
        }
    }

    private static func text(for error: any Error) -> String {
        switch error {
        case HostLogError.journalDisabled:
            String(localized: "The event log is turned off.")
        case HostLogError.claudeNotFound:
            String(localized: "Claude Code isn’t set up on this host.")
        case HostLogError.claudeSettingsNotJSON, HostLogError.hostWriteFailed:
            String(localized: "Claude Code’s settings file couldn’t be changed. Check it on the host, then try again.")
        default:
            HostErrorText.message(for: error)
        }
    }
}
