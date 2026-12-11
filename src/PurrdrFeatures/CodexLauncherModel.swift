import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 主機首頁「Codex 啟動器」的 model(行為規格 §4.2「Session 回報」,ADR-0002 的寫入例外,#796)。【未實測】
///
/// 一律經主機服務:狀態以主機回報為準(含先前 app 用 SSH 裝的,可以還原);打開要使用者確認才安裝,關閉就移除。
/// 主機服務太舊或連不上時照實說明,不退回 SSH。
@MainActor
@Observable
public final class CodexLauncherModel {
    public enum State: Equatable {
        /// 讀取主機狀態中(也是還沒讀之前的狀態)。
        case checking
        /// 沒裝。
        case off
        /// 等使用者確認。
        case confirming
        case installing
        case on
        case removing
        /// 主機回報不能安裝;已安裝的仍是 `on`,可以還原。
        case unsupported
        /// 讀不到主機狀態(主機服務太舊、連不上):不能操作,`message` 說明。
        case unavailable
    }

    public private(set) var state: State = .checking
    /// 上一次操作失敗的說明。
    public private(set) var message: DisplayedError?

    private let host: any CodexLauncherProviding

    public init(host: any CodexLauncherProviding) {
        self.host = host
    }

    /// 開關的值(開啟中、移除中都算開)。
    public var isOn: Bool {
        switch state {
        case .on, .installing, .removing: true
        case .checking, .off, .confirming, .unsupported, .unavailable: false
        }
    }

    /// 讀主機上的安裝狀態:已安裝就是開啟(含平台標示不支援時,仍可還原)。
    public func load() async {
        switch state {
        case .confirming, .installing, .removing: return
        case .checking, .off, .on, .unsupported, .unavailable: break
        }
        message = nil
        state = .checking
        do {
            let inspection = try await host.inspect()
            if inspection.isInstalled {
                state = .on
            } else {
                state = inspection.isSupported ? .off : .unsupported
            }
        } catch {
            state = .unavailable
            message = Self.describe(error)
        }
    }

    /// 使用者打開:請使用者確認。
    public func request() async {
        guard state == .off else { return }
        message = nil
        state = .confirming
    }

    public func cancelConsent() {
        if case .confirming = state { state = .off }
    }

    /// 同意 sheet 開著(等使用者確認安裝)。
    public var isConfirmingInstall: Bool { state == .confirming }

    /// 同意 sheet 的同意鈕:**同步**取走確認狀態、再開 Task 安裝(#1002;與 `ClaudeHooksSettingsModel.acceptInstall()` 同一慣例)。
    @discardableResult
    public func acceptInstall() -> Task<Void, Never>? {
        guard state == .confirming else { return nil }
        state = .installing  // 同步離開確認狀態:sheet 收起時的 cancelConsent() 不會把它改回去
        return Task { await runInstall() }
    }

    /// 使用者確認:安裝。
    public func confirm() async {
        guard case .confirming = state else { return }
        state = .installing
        await runInstall()
    }

    private func runInstall() async {
        do {
            try await host.install()
            state = .on
        } catch {
            state = .off
            message = Self.describe(error)
        }
    }

    /// 關閉:移除啟動器。移除失敗時維持開啟並說明。
    public func turnOff() async {
        guard state == .on else { return }
        message = nil
        state = .removing
        do {
            try await host.restore()
            state = .off
        } catch {
            state = .on
            message = Self.describe(error)
        }
    }

    static func describe(_ error: any Error) -> DisplayedError {
        DisplayedError(text(for: error), error: error)
    }

    private static func text(for error: any Error) -> String {
        switch error {
        case CodexLauncherError.codexAlreadyThere:
            String(localized: "A Codex launcher that Purrdr didn’t add is already on this host, so Purrdr left it unchanged.")
        case CodexLauncherError.unsupported:
            String(localized: "This host can’t use the Codex launcher.")
        default:
            HostErrorText.message(for: error)
        }
    }
}
