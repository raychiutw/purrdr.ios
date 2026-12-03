import Foundation
import Observation
import PurrdrCore

/// 主機首頁的 Claude Code hook 設定(#784):看有沒有裝、單獨關閉;關閉要先確認，唯讀裝置不能改。
@MainActor
@Observable
public final class ClaudeHooksSettingsModel {
    /// hook 區塊的內容。
    public enum Content: Equatable, Sendable {
        case loading
        case loaded(ClaudeHooksState)
        /// 主機服務太舊，沒有這項功能。
        case needsNewerHostService
        case failed(DisplayedError)
    }

    public private(set) var content: Content = .loading
    public private(set) var isReadOnly = false
    /// 等使用者確認關閉。
    public private(set) var isConfirmingTurnOff = false
    public private(set) var isWorking = false
    /// 改設定失敗的說明。
    public private(set) var actionError: DisplayedError?

    private let connection: any HostConnection & ClaudeHooksManaging

    public init(connection: any HostConnection & ClaudeHooksManaging) {
        self.connection = connection
    }

    /// 有裝 hook、不是唯讀裝置、沒有動作進行中:才能關閉。
    public var canTurnOff: Bool {
        guard case .loaded(let state) = content, state.isActive else { return false }
        return !isReadOnly && !isWorking
    }

    /// 讀狀態(畫面出現、下拉重新整理)。
    public func refresh() async {
        isReadOnly = (try? await connection.isReadOnlyDevice()) ?? false
        do {
            content = .loaded(try await connection.claudeHooksState())
        } catch HostServiceError.hostServiceUpdateRequired {
            content = .needsNewerHostService
        } catch {
            content = .failed(DisplayedError(error: error))
        }
    }

    public func requestTurnOff() {
        guard canTurnOff else { return }
        isConfirmingTurnOff = true
    }

    /// 使用者確認:送出關閉。
    public func confirm() async {
        guard isConfirmingTurnOff else { return }
        isConfirmingTurnOff = false
        guard canTurnOff else { return }
        isWorking = true
        actionError = nil
        defer { isWorking = false }
        do {
            content = .loaded(try await connection.removeClaudeHooks())
        } catch {
            actionError = DisplayedError(Self.text(for: error), error: error)
        }
    }

    public func cancelConfirmation() {
        isConfirmingTurnOff = false
    }

    private static func text(for error: any Error) -> String {
        switch error {
        case ClaudeHooksError.claudeNotFound:
            String(localized: "Claude Code isn’t set up on this host.")
        case ClaudeHooksError.claudeSettingsNotJSON, ClaudeHooksError.hostWriteFailed:
            String(localized: "Claude Code’s settings file couldn’t be changed. Check it on the host, then try again.")
        default:
            HostErrorText.message(for: error)
        }
    }
}
