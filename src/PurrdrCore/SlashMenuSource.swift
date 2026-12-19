import Foundation

/// 一個 slash 指令(選單的一列)。
public struct SlashCommand: Sendable, Equatable, Hashable {
    /// 不含 `/` 的名稱。
    public var name: String
    /// 參數提示(例如 `<name>`、`[context]`);沒有參數時為 `nil`。以 `<` 開頭表示必填(行為規格 F9.3)。
    public var argumentHint: String?
    public var summary: String
    /// 在 Agent 輸入框的觸發字元;預設 `/`。Codex 的 skill 是 `$`(主機回報的 `prefix`,purrdr.host#385)。
    public var prefix: String

    public init(name: String, argumentHint: String? = nil, summary: String, prefix: String = "/") {
        self.name = name
        self.argumentHint = argumentHint
        self.summary = summary
        self.prefix = prefix
    }
}

/// 某種 agent 打 `/` 時的選單來源(Agent 設定檔對話紀錄組的 `slashMenu`)(行為規格 F9.1、#37 G17)。
///
/// 這裡只是**資料來源**:選單畫面、篩選與挑選規則(F9.3)屬於 Slash 選單那張票(#15)。
public enum SlashMenuSource: Sendable, Equatable {
    /// 沒有選單(其他 agent)。
    case none
    /// 固定清單(Antigravity、Codex 的內建指令,取自真實錄製選單)。
    case fixed([SlashCommand])
    /// 由主機上發現(Claude:內建、專案、使用者、plugin 指令;#15)。
    case discovered

    /// Antigravity CLI(`agy`)的內建指令與內建 skill:agy 1.6.1 在乾淨資料夾輸入 `/` 的完整選單
    /// (`Fixtures/slash-menu/antigravity-1.6.1.txt`,來源 purrdr.host integration/0.28.0 f47d7145,使用者 skill 已換成 sample-skill-NN、不列),依選單順序。
    /// 說明是照選單縮短的簡述;別名(`quit`、`new`…)不另列。`SlashMenuRecordingTests` 比對名稱。
    static let antigravityCommands: [SlashCommand] = [
        SlashCommand(name: "add-dir", summary: "Add a directory to the workspace"),
        SlashCommand(name: "agents", summary: "List available custom agents"),
        SlashCommand(name: "artifact", summary: "View and review artifacts"),
        SlashCommand(name: "btw", summary: "Ask a side question without interrupting the current task"),
        SlashCommand(name: "changelog", summary: "Show release notes and changes"),
        SlashCommand(name: "clear", summary: "Clear conversation and start a new one"),
        SlashCommand(name: "config", summary: "Open settings panel"),
        SlashCommand(name: "context", summary: "Visualize current context usage"),
        SlashCommand(name: "copy", argumentHint: "[n|btw]", summary: "Copy the last planner response to the clipboard"),
        SlashCommand(name: "credits", summary: "Show remaining G1 credits and purchase link"),
        SlashCommand(name: "detach", summary: "Detach from the shared CLI server, leaving active sessions running"),
        SlashCommand(name: "diff", summary: "View uncommitted changes and per-turn diffs"),
        SlashCommand(name: "effort", summary: "Set the reasoning effort"),
        SlashCommand(name: "exit", summary: "Exit the CLI"),
        SlashCommand(name: "feedback", summary: "Submit qualitative feedback to improve the agent"),
        SlashCommand(name: "fork", argumentHint: "[project_id]", summary: "Create a branch of the current conversation at this point"),
        SlashCommand(name: "help", summary: "Show available commands and keybindings"),
        SlashCommand(name: "hooks", summary: "Manage hook configurations for tool events"),
        SlashCommand(name: "keybindings", summary: "Set custom keybindings"),
        SlashCommand(name: "logout", summary: "Log out"),
        SlashCommand(name: "mcp", summary: "Manage MCP servers"),
        SlashCommand(name: "model", summary: "Set a model, or run a single prompt on another model"),
        SlashCommand(name: "open", summary: "Open a file or view opened/edited files"),
        SlashCommand(name: "permissions", summary: "Manage tool permissions"),
        SlashCommand(name: "plugin", summary: "Manage, discover, install, uninstall, enable, and disable plugins"),
        SlashCommand(name: "projects", summary: "Create and edit projects"),
        SlashCommand(name: "record", summary: "Dictate a prompt using your microphone"),
        SlashCommand(name: "remote-control", argumentHint: "[off]", summary: "Turn on remote control for this session"),
        SlashCommand(name: "rename", summary: "Rename the current conversation"),
        SlashCommand(name: "resume", summary: "Browse and resume past conversations"),
        SlashCommand(name: "rewind", summary: "Rewind conversation to a previous message"),
        SlashCommand(name: "skills", summary: "List available skills"),
        SlashCommand(name: "statusline", summary: "Toggle the statusline"),
        SlashCommand(name: "tasks", summary: "View background tasks"),
        SlashCommand(name: "theme", summary: "Choose a syntax highlighting theme"),
        SlashCommand(name: "thinking", summary: "Toggle streaming the model's full thinking in the transcript"),
        SlashCommand(name: "title", summary: "Toggle custom terminal window title"),
        SlashCommand(name: "upgrade", summary: "Show your plan and open the page to upgrade it"),
        SlashCommand(name: "usage", summary: "View model quota usage"),
        SlashCommand(name: "voice", summary: "Dictate a prompt or talk with the agent by voice"),
        SlashCommand(name: "goal", summary: "Run until the specified goal is completely finished"),
        SlashCommand(name: "compact", summary: "Compact the conversation now to free up the context window"),
        SlashCommand(name: "schedule", summary: "Run an instruction on a recurring schedule or as a one-time timer"),
        SlashCommand(name: "browser", summary: "Invoke a browser agent for web tasks"),
        SlashCommand(name: "plan", summary: "Plan carefully before executing a task"),
        SlashCommand(name: "teamwork", summary: "Invoke a team of agents to tackle large projects"),
        SlashCommand(name: "learn", summary: "Reflect on recent successes or corrections to capture reusable skills or rules"),
        SlashCommand(name: "boost", summary: "Invoke the Boost multi-agent orchestrator for complex tasks"),
        SlashCommand(name: "agy-customizations", summary: "Guide and reference for the Antigravity customization system"),
        SlashCommand(name: "antigravity-guide", summary: "Guide, quick reference, and sitemap for Google Antigravity"),
        SlashCommand(name: "run-workflow", summary: "Write and run a dynamic workflow script that orchestrates many agents"),
        SlashCommand(name: "swarm", summary: "Run several agents in parallel on one task (preview, quota heavy)"),
    ]

    /// Codex TUI 的內建指令:Codex 0.178.0 在乾淨資料夾輸入 `/` 的完整選單
    /// (`Fixtures/slash-menu/codex-0.178.0.txt`,來源 purrdr.host integration/0.28.0 f47d7145),依選單順序。
    /// Codex 的 `/` 選單沒有 skill(skill 用 `$`,由主機回報)。`SlashMenuRecordingTests` 比對名稱。
    static let codexCommands: [SlashCommand] = [
        SlashCommand(name: "usage", summary: "View account usage or use a usage limit reset"),
        SlashCommand(name: "model", summary: "Choose what model and reasoning effort to use"),
        SlashCommand(name: "presets", summary: "Run or save reusable prompts and slash commands"),
        SlashCommand(name: "daybreak", summary: "Learn about broader access for cybersecurity work"),
        SlashCommand(name: "ide", summary: "Include current selection, open files, and other context from your IDE"),
        SlashCommand(name: "permissions", summary: "Choose what Codex is allowed to do"),
        SlashCommand(name: "keymap", summary: "Remap TUI shortcuts"),
        SlashCommand(name: "vim", summary: "Toggle Vim mode for the composer"),
        SlashCommand(name: "experimental", summary: "Toggle experimental features"),
        SlashCommand(name: "approve", summary: "Approve one retry of a recent auto-review denial"),
        SlashCommand(name: "memories", summary: "Configure memory use and generation"),
        SlashCommand(name: "skills", summary: "Use skills to improve how Codex performs specific tasks"),
        SlashCommand(name: "import", summary: "Import setup, this project, and recent chats from Claude Code"),
        SlashCommand(name: "hooks", summary: "View and manage lifecycle hooks"),
        SlashCommand(name: "review", summary: "Review my current changes and find issues"),
        SlashCommand(name: "rename", summary: "Rename the current thread"),
        SlashCommand(name: "new", summary: "Start a new chat during a conversation"),
        SlashCommand(name: "archive", summary: "Archive this session"),
        SlashCommand(name: "delete", summary: "Permanently delete this session"),
        SlashCommand(name: "resume", summary: "Resume a saved chat"),
        SlashCommand(name: "fork", summary: "Fork the current chat"),
        SlashCommand(name: "worktree", summary: "Start or continue a conversation in a new worktree"),
        SlashCommand(name: "app", summary: "Continue this session in the Desktop app"),
        SlashCommand(name: "init", summary: "Create an AGENTS.md file with instructions for Codex"),
        SlashCommand(name: "compact", summary: "Summarize conversation to prevent hitting the context limit"),
        SlashCommand(name: "config", summary: "Configure Codex preferences"),
        SlashCommand(name: "recap", summary: "Summarize the current conversation now"),
        SlashCommand(name: "plan", summary: "Switch to Plan mode"),
        SlashCommand(name: "voice", summary: "Start or stop voice"),
        SlashCommand(name: "goal", summary: "Set or view the goal for a long-running task"),
        SlashCommand(name: "agents", summary: "Open the agent command center"),
        SlashCommand(name: "side", summary: "Start a side conversation"),
        SlashCommand(name: "copy", summary: "Copy the last response or part of it"),
        SlashCommand(name: "export", summary: "Export the conversation as markdown"),
        SlashCommand(name: "raw", summary: "Toggle raw scrollback mode for copy-friendly terminal selection"),
        SlashCommand(name: "tui", summary: "Choose the TUI mode for the next launch"),
        SlashCommand(name: "diff", summary: "Show git diff (including untracked files)"),
        SlashCommand(name: "mention", summary: "Mention a file"),
        SlashCommand(name: "status", summary: "Show current session configuration and token usage"),
        SlashCommand(name: "daemon", summary: "Manage the local background server"),
        SlashCommand(name: "rc", summary: "Manage remote control for the local background server"),
        SlashCommand(name: "warnings", summary: "View retained warnings and diagnostic details"),
        SlashCommand(name: "cd", summary: "Change the current working directory"),
        SlashCommand(name: "pwd", summary: "Show the current working directory"),
        SlashCommand(name: "title", summary: "Configure which items appear in the terminal title"),
        SlashCommand(name: "statusline", summary: "Configure which items appear in the status line"),
        SlashCommand(name: "theme", summary: "Choose a syntax highlighting theme"),
        SlashCommand(name: "pets", summary: "Choose or hide the terminal pet"),
        SlashCommand(name: "mcp", summary: "List MCP tools"),
        SlashCommand(name: "plugins", summary: "Browse plugins"),
        SlashCommand(name: "logout", summary: "Log out of Codex"),
        SlashCommand(name: "exit", summary: "Exit Codex"),
        SlashCommand(name: "feedback", summary: "Send logs to maintainers or save a ZIP"),
        SlashCommand(name: "ps", summary: "List background terminals"),
        SlashCommand(name: "stop", summary: "Stop all background terminals"),
        SlashCommand(name: "clear", summary: "Clear the terminal and start a new chat"),
        SlashCommand(name: "subagents", summary: "Switch between this session's subagents"),
    ]
}
