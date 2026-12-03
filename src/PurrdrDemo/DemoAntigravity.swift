import Foundation
import PurrdrCore

/// Antigravity 的 Demo 內容(#446):`-demoAntigravity` 情境多一個 Antigravity Agent「garden」(w4:p1)。
///
/// 對話紀錄是 agy 1.5.14 真實格式(`USER_INPUT`、`PLANNER_RESPONSE`、`GENERIC`),畫面是真實錄製的閒置畫面改成假資料
/// (accept-edits 模式、Gemini 4 Neon · medium)。範例內容自己寫。
enum DemoAntigravity {
    static let paneID = "w4:p1"
    static let workspaceID = "w4"
    static let conversationID = "d3m0a9a9-0000-4000-8000-000000000004"
    static let cwd = "/Users/demo/garden"

    /// 示範對話的模型、effort 與 context(最後一則模型回覆的輸入加快取 token;送出 prompt 後多一則回覆)。
    static let metadata = TranscriptMetadata(model: "Gemini 4 Neon", contextTokens: 3600 + 5100, effort: "medium")
    static let contextAfterReply = 3700 + 5200

    static let session = DemoTranscripts.Session(
        sessionID: conversationID, cwd: cwd, paneID: paneID,
        messages: [
            userInput(0, "2026-11-16T10:00:00Z", "Add a watering schedule for the tomatoes to schedule.md"),
            planner(1, "2026-11-16T10:00:02Z", thinking: "Checking the existing notes before writing the schedule.",
                    tools: [(name: "read_file", path: "/Users/demo/garden/schedule.md")]),
            output(2, "2026-11-16T10:00:04Z", "Showing lines 1-2 of 2\n1: # Garden schedule\n2: - Basil: every 2 days"),
            planner(3, "2026-11-16T10:00:06Z", tools: [(name: "edit_file", path: "/Users/demo/garden/schedule.md")]),
            output(4, "2026-11-16T10:00:09Z", "The file has been updated."),
            planner(5, "2026-11-16T10:00:11Z", text: "Added **Tomatoes: daily at dawn** to `schedule.md`."),
        ], metadata: metadata, isAntigravity: true)

    /// 一開始的權限模式:accept-edits。
    static let initialMode: AgentPermissionMode = .acceptEdits

    /// Shift+Tab 的輪替:auto → plan → default → accept-edits → auto(真實錄製實測,#447)。
    static func nextMode(after mode: AgentPermissionMode) -> AgentPermissionMode {
        switch mode {
        case .auto: .plan
        case .plan: .normal
        case .normal: .acceptEdits
        default: .auto
        }
    }

    /// 閒置畫面(真實錄製 `agy-idle-*` 的結構):輸入框上方是模式的提示行,右下角「模式 · Gemini 4 Neon · medium」
    /// (default 模式沒有提示行,狀態列也沒有模式那一段)。
    static func screen(mode: AgentPermissionMode) -> String {
        let hint: String
        let status: String
        switch mode {
        case .auto:
            hint = "Auto mode: edits & safe commands auto-approved (shift+tab to cycle)"
            status = "auto · Gemini 4 Neon · medium"
        case .plan:
            hint = "Plan mode: research & plan only (shift+tab to cycle)"
            status = "plan · Gemini 4 Neon · medium"
        case .acceptEdits:
            hint = "Accept-edits mode: file edits auto-approved (shift+tab to cycle)"
            status = "accept-edits · Gemini 4 Neon · medium"
        default:
            hint = ""
            status = "Gemini 4 Neon · medium"
        }
        let rule = String(repeating: "─", count: 98)
        let pad = String(repeating: " ", count: max(2, 98 - "? for shortcuts".count - status.count))
        return """
              ▄▀▀▄        Antigravity CLI 1.5.14
             ▀▀▀▀▀▀       demo@example.com (Google AI Pro)
            ▀▀▀▀▀▀▀▀      Gemini 4 Neon (Medium)
           ▄▀▀    ▀▀▄     /Users/demo/garden

        \(rule)
        > \(hint)
        \(rule)
        ? for shortcuts\(pad)\(status)
        """
    }

    /// 送出 prompt 後接在對話後面的訊息:`!` 指令與一般訊息都只回示範說明。
    static func reply(to prompt: String, startingAt step: Int, at date: Date) -> [TranscriptMessage] {
        let stamp = { (date: Date) in date.formatted(.iso8601) }
        return [
            userInput(step, stamp(date), prompt),
            planner(step + 1, stamp(date.addingTimeInterval(2)), text: """
            This is the demo host, so nothing actually ran. On your own computer, the agent would pick up your message \
            and its reply would appear here.
            """),
        ]
    }

    /// 範例 snapshot 的 w4 項目(workspace、tab、pane、版面、agent)。
    static var snapshotEntries: [String: [[String: Any]]] {
        let session: [String: Any] = ["source": "herdr:antigravity_cli", "agent": "agy", "kind": "id", "value": conversationID]
        let scroll: [String: Any] = ["offset_from_bottom": 0, "max_offset_from_bottom": 0, "viewport_rows": 32]
        return [
            "workspaces": [[
                "workspace_id": workspaceID, "number": 4, "label": "garden", "focused": false, "pane_count": 1, "tab_count": 1,
                "active_tab_id": "w4:t1", "agent_status": "done",
            ]],
            "tabs": [[
                "tab_id": "w4:t1", "workspace_id": workspaceID, "number": 1, "label": "1", "focused": false, "pane_count": 1,
                "agent_status": "done",
            ]],
            "panes": [[
                "pane_id": paneID, "terminal_id": "term_demo05", "workspace_id": workspaceID, "tab_id": "w4:t1", "focused": false,
                "cwd": cwd, "foreground_cwd": cwd, "agent": "agy", "terminal_title": "Garden watering schedule",
                "terminal_title_stripped": "Garden watering schedule", "agent_status": "done", "agent_session": session, "scroll": scroll,
                "revision": 1,
            ]],
            "layouts": [[
                "workspace_id": workspaceID, "tab_id": "w4:t1", "zoomed": false, "area": ["x": 0, "y": 0, "width": 160, "height": 40],
                "focused_pane_id": paneID,
                "panes": [["pane_id": paneID, "focused": true, "rect": ["x": 0, "y": 0, "width": 160, "height": 40]]], "splits": [],
            ]],
            "agents": [[
                "terminal_id": "term_demo05", "agent": "agy", "terminal_title": "Garden watering schedule",
                "terminal_title_stripped": "Garden watering schedule", "agent_status": "done", "agent_session": session,
                "workspace_id": workspaceID, "tab_id": "w4:t1", "pane_id": paneID, "focused": false, "state_change_seq": 5,
                "cwd": cwd, "foreground_cwd": cwd, "revision": 1,
            ]],
        ]
    }

    // MARK: - 訊息(示範內容直接是已解析的訊息,真主機由主機服務做)

    /// 這是不是 Antigravity 示範對話的路徑。
    static func isTranscript(path: String) -> Bool { path.contains("/.gemini/antigravity-cli/") }

    private static func messageID(_ step: Int, _ createdAt: String) -> String { "agy:\(createdAt):\(step)" }

    private static func userInput(_ step: Int, _ createdAt: String, _ text: String) -> TranscriptMessage {
        TranscriptMessage(id: messageID(step, createdAt), role: .user, date: TranscriptJSON.date(createdAt), parts: [.text(text)])
    }

    /// 模型回覆:思考、文字與工具呼叫(`tools` 的路徑同時是呼叫的輸入)。
    private static func planner(
        _ step: Int, _ createdAt: String, text: String? = nil, thinking: String? = nil, tools: [(name: String, path: String)] = []
    ) -> TranscriptMessage {
        var parts: [TranscriptPart] = []
        if let thinking { parts.append(.thinking(thinking)) }
        if let text { parts.append(.text(text)) }
        for (position, tool) in tools.enumerated() {
            parts.append(.toolCall(id: "agy-\(step):\(position)", name: tool.name, input: tool.path, path: tool.path))
        }
        return TranscriptMessage(id: messageID(step, createdAt), role: .assistant, date: TranscriptJSON.date(createdAt), parts: parts)
    }

    /// 工具輸出(回給上一步的第一個工具呼叫)。
    private static func output(_ step: Int, _ createdAt: String, _ text: String) -> TranscriptMessage {
        TranscriptMessage(
            id: messageID(step, createdAt), role: .user, date: TranscriptJSON.date(createdAt),
            parts: [.toolResult(callID: "agy-\(step - 1):0", text: text, isError: false)])
    }
}
