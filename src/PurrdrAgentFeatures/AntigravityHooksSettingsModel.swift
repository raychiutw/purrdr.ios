import Foundation
import Observation
import PurrdrCore

/// 主機設定頁 Agent → Antigravity 的手機核准設定(#970,比照 Claude Code hook 的 `ClaudeHooksSettingsModel`):看有沒有裝、開啟、單獨關閉;開啟與關閉都要先確認，唯讀裝置不能改。
/// 讀狀態(含先問唯讀,它走撥號、不經 hook 請求)、開啟、關閉都在同一個期限(`requestDeadline`)內:橋接卡住時轉成失敗、可重試，不會永遠停在載入中。
/// 連線層的 hook 請求另有自己的期限(`HTTPSHostConnection`);兩者都是 20 秒,哪一個先到都轉成逾時。
@MainActor
@Observable
public final class AntigravityHooksSettingsModel: HostSettingModel {
    /// hook 區塊的內容。
    public enum Content: Equatable, Sendable {
        case loading
        case loaded(AntigravityHooksState)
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
    public var confirmation: Confirmation? { actions.confirmation }
    public var isConfirmingInstall: Bool { confirmation == .install }
    public var isConfirmingTurnOff: Bool { confirmation == .turnOff }
    public var isWorking: Bool { actions.isWorking }
    /// 改設定失敗的說明。
    public var actionError: DisplayedError? { actions.actionError }
    /// 確認、處理中與失敗說明的共用狀態(#1020)。
    private var actions = HostSettingActionState<Confirmation>()

    /// 讀狀態、開啟、關閉各自的期限。
    public static let requestDeadline = HostCommandDeadline.standard

    private let request: HostSettingRequest<any HostConnection & AntigravityHooksManaging>
    @ObservationIgnored private var refreshes = HostSettingRefreshSequence()

    public init(connection: any HostConnection & AntigravityHooksManaging, sleep: @escaping Sleep = Sleeping.task) {
        request = HostSettingRequest(connection: connection, sleep: sleep)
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

    /// 主機上找不到 Antigravity(還沒執行過):開關停用、畫面說明下一步。
    public var isAntigravityMissing: Bool {
        guard case .loaded(let state) = content else { return false }
        return !state.antigravityFound
    }

    /// 讀狀態(畫面出現、下拉重新整理)。
    public func refresh() async {
        let ticket = refreshes.begin()
        do {
            let (readOnly, state) = try await request.bounded { connection in
                // 三個設定項一致(#1065):讀不到唯讀與否時先當可寫(`readOnlyOrWritable`),送出時由主機拒絕。
                let readOnly = await readOnlyOrWritable(connection)
                return (readOnly, try await connection.antigravityHooksState())
            }
            guard refreshes.isCurrent(ticket) else { return }
            isReadOnly = readOnly
            content = .loaded(state)
        } catch HostServiceError.hostServiceUpdateRequired {
            guard refreshes.isCurrent(ticket) else { return }
            content = .needsNewerHostService
        } catch {
            guard refreshes.isCurrent(ticket) else { return }
            content = .failed(DisplayedError(error: error))
        }
    }

    /// hook 沒裝、Antigravity 在、設定沒被鎖、不是唯讀裝置、沒有動作進行中:才能開啟。
    public var canInstall: Bool {
        guard case .loaded(let state) = content, state.antigravityFound, !state.isActive, state.lockedReason == nil else { return false }
        return !isReadOnly && !isWorking
    }

    public func requestInstall() {
        guard canInstall else { return }
        actions.request(.install)
    }

    /// 使用者同意:送出安裝。主機回來仍沒裝上(例如設定被鎖)就說明原因,不假裝成功。
    /// 對話框的「開啟」按鈕用:**同步**把確認收掉再開始送出。按鈕動作之後系統才把 `isPresented` 設回 false(會呼叫 `cancelConfirmation()`),
    /// 若把動作丟進 `Task { await … }` 等它執行時確認已被收掉、什麼都不會送。
    @discardableResult
    public func acceptInstall() -> Task<Void, Never>? {
        guard actions.accept(.install) else { return nil }
        return Task { await runInstall() }
    }

    private func runInstall() async {
        guard canInstall else { return }
        actions.begin()
        defer { actions.finish() }
        do {
            let state = try await request.bounded { try await $0.installAntigravityHooks() }
            content = .loaded(state)
            if !state.isActive {
                let reason = String(localized: "Antigravity’s settings don’t allow this. Check them on the host, then try again.")
                actions.fail(DisplayedError(reason, category: "AntigravityHooks", code: "hook_not_installed"))
            }
        } catch {
            actions.fail(DisplayedError(Self.text(for: error), error: error))
        }
    }

    public func requestTurnOff() {
        guard canTurnOff else { return }
        actions.request(.turnOff)
    }

    /// 使用者確認:送出關閉。
    /// 同 `acceptInstall()`,給關閉的確認按鈕。
    @discardableResult
    public func acceptTurnOff() -> Task<Void, Never>? {
        guard actions.accept(.turnOff) else { return nil }
        return Task { await runTurnOff() }
    }

    private func runTurnOff() async {
        guard canTurnOff else { return }
        actions.begin()
        defer { actions.finish() }
        do {
            content = .loaded(try await request.bounded { try await $0.removeAntigravityHooks() })
        } catch {
            actions.fail(DisplayedError(Self.text(for: error), error: error))
        }
    }

    public func cancelConfirmation() {
        actions.cancel()
    }

    private static func text(for error: any Error) -> String {
        switch error {
        case AntigravityHooksError.antigravityNotFound:
            String(localized: "Antigravity isn’t set up on this host. Open it there once, then try again.")
        case AntigravityHooksError.antigravitySettingsNotJSON, AntigravityHooksError.hostWriteFailed:
            String(localized: "Antigravity’s settings file couldn’t be changed. Check it on the host, then try again.")
        default:
            HostErrorText.message(for: error)
        }
    }
}
