import Foundation
import Observation
import PurrdrCore

/// 主機設定頁 Agent → Codex 的「Codex 標題設定」(#1014、purrdr.host#229、purrdr.host#ADR-0028;比照 `ClaudeHooksSettingsModel`):
/// 看現在有沒有開、同意後開啟、還原成開啟之前。開啟前**每次**都要確認(不記住:改的是另一個工具的設定檔),還原不用再問
/// (只移除 Purrdr 加的那一項);唯讀裝置只能看。
/// 讀狀態(含先問唯讀,它走撥號、不經設定請求)、開啟、還原都在同一個期限(`requestDeadline`)內:橋接卡住時轉成失敗、可重試。
@MainActor
@Observable
public final class CodexPaneTitleSettingsModel {
    public enum Content: Equatable, Sendable {
        case loading
        case loaded(CodexPaneTitleSetting)
        /// 主機連得上、但主機服務沒宣告這項功能:不給開關與按鈕,畫面改顯示更新提示(帶已安裝版本,更新指令依它決定)。
        case needsNewerHostService(installedVersion: String?)
        case failed(DisplayedError)
    }

    /// 動作完成後要告訴使用者的事。
    public enum Notice: Equatable, Sendable {
        /// 開啟了:已經開著的 Codex 要重開才會用到。
        case restartCodex
        /// 還原了。
        case restored
        /// 還原時主機沒有動任何檔案,原因照實說明。
        case restoreSkipped(CodexPaneTitleRestoreOutcome.Skipped)
    }

    /// 使用者要確認的動作(只有開啟要問)。
    public enum Confirmation: Equatable, Sendable {
        case install
    }

    public private(set) var content: Content = .loading
    public private(set) var isReadOnly = false
    /// 正在等使用者確認的動作;沒有就是 `nil`。
    public private(set) var confirmation: Confirmation?
    public var isConfirmingInstall: Bool { confirmation == .install }
    public private(set) var isWorking = false
    /// 改設定失敗的說明。
    public private(set) var actionError: DisplayedError?
    /// 主機回報的失敗原因(原文,只給預設收合的「詳細資訊」);沒有就是 `nil`。
    public private(set) var actionDetail: String?
    public private(set) var notice: Notice?

    /// 讀狀態、開啟、還原各自的期限。
    public static let requestDeadline = HostCommandDeadline.standard

    private let connection: any HostConnection & CodexPaneTitleManaging
    private let sleep: Sleep

    public init(connection: any HostConnection & CodexPaneTitleManaging, sleep: @escaping Sleep = Sleeping.task) {
        self.connection = connection
        self.sleep = sleep
    }

    /// 還沒讀過(頁面出現時才讀一次)。
    public var needsLoad: Bool { content == .loading }

    /// 讀不到狀態(逾時、連不上):說明並給「再試一次」。主機服務太舊不算(沒有這項功能,不提供入口)。
    public var loadFailed: Bool {
        if case .failed = content { return true }
        return false
    }

    /// 讀狀態(頁面出現、下拉重新整理)。
    public func refresh() async {
        do {
            let (readOnly, setting) = try await bounded { connection in
                // 與 Claude Code hook 一致:讀不到唯讀與否時先當可寫,真的送出時才由主機回 `readOnlyDevice`、切成唯讀。
                let readOnly = (try? await connection.isReadOnlyDevice()) ?? false
                return (readOnly, try await connection.codexPaneTitleSetting())
            }
            isReadOnly = readOnly
            content = .loaded(setting)
        } catch HostServiceError.hostServiceUpdateRequired(_, let installed) {
            content = .needsNewerHostService(installedVersion: installed)
        } catch {
            content = .failed(DisplayedError(error: error))
        }
    }

    /// 還沒開、設定檔能安全修改、不是唯讀裝置、沒有動作進行中:才能開啟(已開啟的不會再送,不重複修改)。
    public var canInstall: Bool {
        guard case .loaded(let setting) = content, setting.state == .notEnabled else { return false }
        return !isReadOnly && !isWorking
    }

    /// 這一項是 Purrdr 加的、現在還在、不是唯讀裝置、沒有動作進行中:才能還原(原本就有的不動)。
    public var canRestore: Bool {
        guard case .loaded(let setting) = content, setting.state == .enabled, setting.installedByPurrdr else { return false }
        return !isReadOnly && !isWorking
    }

    public func requestInstall() {
        guard canInstall else { return }
        confirmation = .install
    }

    /// 使用者同意:送出開啟。主機回來仍沒開上就說明,不假裝成功。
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
        clearResults()
        defer { isWorking = false }
        do {
            let outcome = try await bounded { try await $0.installCodexPaneTitle() }
            content = .loaded(outcome.setting)
            if outcome.setting.state == .enabled {
                notice = outcome.restartRequired ? .restartCodex : nil
            } else {
                let reason = String(localized: "Codex’s settings didn’t change. Check them on the host, then try again.")
                actionError = DisplayedError(reason, category: "CodexPaneTitle", code: "not_enabled_after_install")
            }
        } catch {
            fail(error)
        }
    }

    /// 還原:不用再問,直接送。結果照實告訴使用者(沒動檔案時說明原因,不說成已還原)。
    public func restore() async {
        guard canRestore else { return }
        isWorking = true
        clearResults()
        defer { isWorking = false }
        do {
            let outcome = try await bounded { try await $0.restoreCodexPaneTitle() }
            content = .loaded(outcome.setting)
            notice = outcome.restored ? .restored : .restoreSkipped(outcome.skipped ?? .unknown)
        } catch {
            fail(error)
        }
    }

    private func clearResults() {
        actionError = nil
        actionDetail = nil
        notice = nil
    }

    /// 主機回唯讀裝置:切成唯讀(不當成一般失敗);其餘照說明顯示,主機給的原因另放詳細資訊。
    private func fail(_ error: any Error) {
        if case HostServiceError.readOnlyDevice = error {
            isReadOnly = true
            return
        }
        actionError = DisplayedError(Self.text(for: error), error: error)
        switch error {
        case CodexPaneTitleError.failed(let reason), CodexPaneTitleError.hostWriteFailed(let reason):
            actionDetail = reason.isEmpty ? nil : reason
        default:
            actionDetail = nil
        }
    }

    public func cancelConfirmation() {
        confirmation = nil
    }

    /// 在期限內等結果;到期丟 `HostCommandError.deadlineExceeded`、不等卡住的請求配合取消。
    private func bounded<Value: Sendable>(
        _ operation: @escaping @Sendable (any HostConnection & CodexPaneTitleManaging) async throws -> Value
    ) async throws -> Value {
        let connection = connection
        return try await HostCommandDeadline.run(Self.requestDeadline, sleep: sleep) { try await operation(connection) }
    }

    private static func text(for error: any Error) -> String {
        switch error {
        case CodexPaneTitleError.configNotFound:
            String(localized: "Codex isn’t set up on this host. Open Codex there once, then try again.")
        case CodexPaneTitleError.configUnsafe:
            String(localized: "Purrdr can’t safely change Codex’s settings file, so nothing was changed. Check the file on the host, then try again.")
        case CodexPaneTitleError.permissionDenied:
            String(localized: "Purrdr isn’t allowed to change Codex’s settings file on this host. Check the file’s permissions there, then try again.")
        case CodexPaneTitleError.hostWriteFailed:
            String(localized: "Purrdr couldn’t write to Codex’s settings file on this host. Check that the file and its folder can be changed there, then try again.")
        case CodexPaneTitleError.failed:
            String(localized: "Something went wrong while changing Codex’s settings. Try again in a moment.")
        default:
            HostErrorText.message(for: error)
        }
    }
}
