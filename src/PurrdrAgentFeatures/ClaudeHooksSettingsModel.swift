import Foundation
import Observation
import PurrdrCore

/// 主機首頁的 Claude Code hook 設定(#784、#989):看有沒有裝、開啟、單獨關閉;開啟與關閉都要先確認，唯讀裝置不能改。
/// 讀狀態(含先問唯讀,它走撥號、不經 hook 請求)、開啟、關閉都在同一個期限(`requestDeadline`)內:橋接卡住時轉成失敗、可重試，不會永遠停在載入中。
/// 連線層的 hook 請求另有自己的期限(`HTTPSHostConnection`);兩者都是 20 秒,哪一個先到都轉成逾時。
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
    /// 使用者要確認的動作。
    public enum Confirmation: Equatable, Sendable {
        /// 同意開啟。
        case install
        /// 確認關閉。
        case turnOff
    }

    /// 正在等使用者確認的動作;沒有就是 `nil`。
    public private(set) var confirmation: Confirmation?
    public var isConfirmingInstall: Bool { confirmation == .install }
    public var isConfirmingTurnOff: Bool { confirmation == .turnOff }
    public private(set) var isWorking = false
    /// 改設定失敗的說明。
    public private(set) var actionError: DisplayedError?

    /// 讀狀態、開啟、關閉各自的期限。
    public static let requestDeadline = HostCommandDeadline.standard

    private let connection: any HostConnection & ClaudeHooksManaging

    private let sleep: Sleep

    public init(connection: any HostConnection & ClaudeHooksManaging, sleep: @escaping Sleep = Sleeping.task) {
        self.connection = connection
        self.sleep = sleep
    }

    /// 有裝 hook、不是唯讀裝置、沒有動作進行中:才能關閉。
    public var canTurnOff: Bool {
        guard case .loaded(let state) = content, state.isActive else { return false }
        return !isReadOnly && !isWorking
    }

    /// 還沒讀過(聊天卡片出現時才讀一次)。
    public var needsLoad: Bool { content == .loading }

    /// 讀不到狀態(逾時、連不上):卡片說明並給「再試一次」。主機服務太舊不算(沒有這項功能,不提供入口)。
    public var loadFailed: Bool {
        if case .failed = content { return true }
        return false
    }

    /// 讀狀態(畫面出現、下拉重新整理)。
    public func refresh() async {
        do {
            let (readOnly, state) = try await bounded { connection in
                let readOnly = (try? await connection.isReadOnlyDevice()) ?? false
                return (readOnly, try await connection.claudeHooksState())
            }
            isReadOnly = readOnly
            content = .loaded(state)
        } catch HostServiceError.hostServiceUpdateRequired {
            content = .needsNewerHostService
        } catch {
            content = .failed(DisplayedError(error: error))
        }
    }

    /// hook 沒裝、Claude Code 在、設定沒被鎖、不是唯讀裝置、沒有動作進行中:才能開啟。
    public var canInstall: Bool {
        guard case .loaded(let state) = content, state.claudeFound, !state.isActive, state.lockedReason == nil else { return false }
        return !isReadOnly && !isWorking
    }

    public func requestInstall() {
        guard canInstall else { return }
        confirmation = .install
    }

    /// 使用者同意:送出安裝。主機回來仍沒裝上(例如設定被鎖)就說明原因,不假裝成功。
    /// 裝好後不提示「重開 Claude」:Claude Code 官方文件寫設定檔裡 hook 的直接修改「normally picked up automatically by the file watcher」
    /// (code.claude.com/docs/en/hooks,2026-12-06 查證),已在跑的 session 也會載入,所以不像 Agent 整合(#828)要重開。
    /// 文件用「normally」,實機是否每次都生效待真機確認(PR 的真機清單)。
    ///
    /// 對話框的「開啟」按鈕用:**同步**把確認收掉再開始送出(#1002)。按鈕動作之後系統才把 `isPresented` 設回 false(會呼叫 `cancelConfirmation()`),
    /// 若把動作丟進 `Task { await … }`,等它執行時確認已被收掉、`guard confirmation == …` 擋下而什麼都不送。
    @discardableResult
    public func acceptInstall() -> Task<Void, Never>? {
        guard confirmation == .install else { return nil }
        confirmation = nil
        return Task { await runInstall() }
    }

    private func runInstall() async {
        guard canInstall else { return }
        isWorking = true
        actionError = nil
        defer { isWorking = false }
        do {
            let state = try await bounded { try await $0.installClaudeHooks() }
            content = .loaded(state)
            if !state.isActive {
                let reason = String(localized: "Claude Code’s settings don’t allow this. Check them on the host, then try again.")
                actionError = DisplayedError(reason, category: "ClaudeHooks", code: "hook_not_installed")
            }
        } catch {
            actionError = DisplayedError(Self.text(for: error), error: error)
        }
    }

    public func requestTurnOff() {
        guard canTurnOff else { return }
        confirmation = .turnOff
    }

    /// 使用者確認:送出關閉。同 `acceptInstall()`,給關閉的確認按鈕(#1002)。
    @discardableResult
    public func acceptTurnOff() -> Task<Void, Never>? {
        guard confirmation == .turnOff else { return nil }
        confirmation = nil
        return Task { await runTurnOff() }
    }

    private func runTurnOff() async {
        guard canTurnOff else { return }
        isWorking = true
        actionError = nil
        defer { isWorking = false }
        do {
            content = .loaded(try await bounded { try await $0.removeClaudeHooks() })
        } catch {
            actionError = DisplayedError(Self.text(for: error), error: error)
        }
    }

    public func cancelConfirmation() {
        confirmation = nil
    }

    /// 在期限內等結果;到期丟 `HostCommandError.deadlineExceeded`、不等卡住的請求配合取消。
    private func bounded<Value: Sendable>(
        _ operation: @escaping @Sendable (any HostConnection & ClaudeHooksManaging) async throws -> Value
    ) async throws -> Value {
        let connection = connection
        return try await HostCommandDeadline.run(Self.requestDeadline, sleep: sleep) { try await operation(connection) }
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
