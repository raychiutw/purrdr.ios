import Foundation
import PurrdrCore

/// 測試替身:扮演主機服務,把 herdr 的結束原文與 stderr 分類成 `pane.terminal.closed` 的 code。
/// **不是 app 的解析路徑,不進任何出貨的 target**(app 只讀主機給的 code,purrdr.ios#1412);
/// 與主機服務的一致性由共用案例 `protocol/terminal-close-cases.json` 守住(`TerminalCloseCodeTests`)。
public enum HostSideTerminalClose {
    public static func code(closedReason reason: String?) -> HostServiceProtocol.PaneTerminalCloseCode {
        let reason = reason ?? ""
        if reason == "detached" { return .detached }
        if reason == "terminal attach taken over" { return .takenOver }
        if reason.contains("already has an attached client") { return .alreadyAttached }
        if reason.hasSuffix(" not found") { return .notFound }
        if reason.hasPrefix("terminal "), reason.hasSuffix(" exited") { return .exited }
        return .unknown
    }

    public static func code(failedStderr stderr: String) -> HostServiceProtocol.PaneTerminalCloseCode {
        stderr.contains("command not found") ? .herdrNotInstalled : .unknown
    }
}
