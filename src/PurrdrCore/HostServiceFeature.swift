import Foundation

/// HTTPS 主機的功能名稱(#283),用來說明是哪個功能需要更新主機服務。版本門檻只有一個(`HostServiceRequirement`),不逐項登記
/// (唯一例外:查狀態與更新主機服務本身,見 `HostServiceRequirement.canUpdateFromApp`);
/// `HTTPSHostConnection` 送出前呼叫 `requireHostService(_:)`,版本不足丟 `HostServiceError.hostServiceUpdateRequired`。
public enum HostServiceFeature: String, Sendable, Hashable, CaseIterable {
    /// 主機取檔 `file.stat`／`file.read`(#227)。
    case fileFetch
    /// 新增聊天(`agent.start`)與 workspace／worktree 操作(#287)。
    case workspaceOperations
    /// 上傳圖片與檔案 `file.upload.start`／`file.upload.chunk`(#288)。
    case fileUpload
    /// 列表預覽與 subagent／workflow／委派讀取(`transcript.previews`／`.subagent`／`.workflow`／`.delegation`,#289)。
    case transcriptPreviewsAndDelegations
    /// 從 app 管理主機服務 `host_service.*`(#290)。
    case hostServiceManagement
    /// 列出與撤銷已配對裝置 `devices.list`／`devices.revoke`(#291)。
    case pairedDevices
    /// 主機服務代裝推播外掛 `push.*`。
    case pushPlugin
    /// Agent 觀察者：「可能卡住」「仍在等你」推播、Send When Done(raychiutw/purrdr.host#25)。
    case agentObserver
    /// 讀 Pane 畫面 `pane.read`(#303):提問卡、計畫卡、建議提示詞、slash 面板與即時預覽。
    case paneRead
    /// 列出資料夾過去的 session 與以 `resume_session` 續接(`sessions.list`／`agent.start`,#309)。
    case sessionResume
    /// 送出前比對 `expected_session`,不符回 `pane_changed`(#304、raychiutw/purrdr.host#29)。
    case sendExpectations
    /// 變更頁的唯讀 git 讀取 `git.status`／`git.diff`(#310)。
    case gitChanges
    /// 測試通知 `push.test`(raychiutw/purrdr.host#60)。
    case pushTest
    /// 對話紀錄視窗的位元組上限 `transcript.window` 的 `max_bytes`(#356、raychiutw/purrdr.host#52)。
    case transcriptWindowMaxBytes
    /// 方案用量 `usage.codex`／`usage.claude`(raychiutw/purrdr.host#62)。
    case planUsage
    /// 每個 Claude session 的 context 用量 `usage.session_context`(raychiutw/purrdr.host#62、#64)。
    case sessionContext
    /// 用量擷取(Claude status line 包裝)的狀態、安裝與還原 `claude_usage.status`／`install`／`remove`;後兩者是寫入類。
    case claudeUsageSetup
    /// 資料夾瀏覽 `directory.list` 與 `welcome.home_directory`(raychiutw/purrdr.host#26)。
    case directoryBrowsing
    /// 主機服務直接送推播:`push.*` 結果的 `direct_push`(有的話 `push.install` 不安裝外掛)。
    case directPush
    /// 取檔放行使用者 prompt 裡 Purrdr 上傳資料夾的路徑(raychiutw/purrdr.host#73、#430);更舊的主機服務一律回 `denied`。
    case userUploadFetch
    /// 重新命名 Tab `tab.rename`(#458、raychiutw/purrdr.host#78)。
    case tabRename
    /// 在既有 Workspace 新增 Tab `tab.create`(raychiutw/purrdr.host#90,0.15.0)。
    case tabCreate
    /// 關閉 Tab `tab.close`(raychiutw/purrdr.host#91,0.15.0;最後一個 Tab 會連 Workspace 一起關,仍回成功)。
    case tabClose
    /// `agents.list` 帶 `tabs`、`panes`、`layouts`(Tab 名稱、純終端機 Tab、同 Tab 合一列、版面圖)。
    case agentsListLayout
    /// Claude 的 slash 清單 `slash.list`(raychiutw/purrdr.host#106,0.17.0;使用者層與 plugin,不含內建與專案層)。
    case slashList
    /// 方案用量走 API(raychiutw/purrdr.host#141、#142,ADR-0023):`usage.claude`／`usage.codex` 的 `refresh`、帳號與 `stale`,以及 `usage.antigravity`;Claude 不再需要安裝包裝。
    case planUsageAPI
    /// 啟動 Agent 帶允許清單內的參數 `agent.start` 的 `args`(raychiutw/purrdr.host#148,0.19.0):恢復 Antigravity 對話、略過權限保護。
    case agentStartArguments
    /// herdr 主題 `herdr_theme.read` 與主題參考檔 `theme_reference.*`(raychiutw/purrdr.host#155,0.19.0;以 `welcome.features` 的 `herdr_theme` 判斷)。
    case herdrTheme
    /// Agent 請求與手機核准 `agent_requests.subscribe`、`permission.answer`(raychiutw/purrdr.host#129,0.19.0;以 `welcome.features` 的 `agent_requests` 判斷)。
    case agentRequests
    /// Claude Code hook 的狀態與單獨還原 `claude_hooks.status`／`remove`(raychiutw/purrdr.host#128)。
    case claudeHooks
    /// Codex 啟動器 `codex_launcher.status`／`install`／`remove`(raychiutw/purrdr.host#147;以 `welcome.features` 的 `codex_launcher` 判斷)。
    case codexLauncher
    /// 聊天通道 `conversation.*` 與 `transcript.workflow_run`(raychiutw/purrdr.host#158、#162,ADR-0024;以 `welcome.features` 的 `conversation_channel` 判斷)。
    case conversationChannel
    /// `directory.list` 帶 `include_files` 回資料夾與檔案項目(raychiutw/purrdr.host#171;以 `welcome.features` 的 `directory_list_files` 或回應有 `entries` 判斷):檔案頁。
    case directoryListFiles
    /// You Should Know 的「略過」「深入了解」`you_should_know.dismiss`／`learn_more`(raychiutw/purrdr.host#172;以 `welcome.features` 的 `you_should_know_actions` 判斷)。
    case youShouldKnowActions
    /// 上傳檔案到任意資料夾 `folder.upload.start`／`chunk`(raychiutw/purrdr.host#174;以 `welcome.features` 的 `folder_upload` 判斷)。
    case folderUpload
    /// 在場回報 `pane.report_presence`(raychiutw/purrdr.host#174;以 `welcome.features` 的 `pane_presence` 判斷)。
    case panePresence
    /// `slash.list` 帶 `pane_id` 多回專案層與 session 層的指令(raychiutw/purrdr.host#176;以 `welcome.features` 的 `slash_list_context` 判斷)。
    case slashListContext
    /// `slash.list` 帶 `per_agent` 依 Agent 分開列(Codex、Antigravity 的 skill;raychiutw/purrdr.host#385;以 `welcome.features` 的 `slash_list_agents` 判斷)。
    case slashListAgents
    /// `slash.list` 也接受其他對話來源的 pane id(`welcome.features` 的 `slash_list_sources`)。
    case slashListSources
    /// 還原舊版 app 加進 authorized_keys 的公鑰 `authorized_key.restore`(raychiutw/purrdr.host#177;以 `welcome.features` 的 `authorized_key_restore` 判斷)。
    case authorizedKeyRestore
    /// 裝置撤銷自己的權杖 `device.revoke_self`(raychiutw/purrdr.host#182;以 `welcome.features` 的 `device_revoke_self` 判斷)。
    case deviceRevokeSelf
    /// 更新頻道 `host_service.status` 的 `channel` 與 `host_service.set_channel`(raychiutw/purrdr.host#190,0.23.0;以 `welcome.features` 的 `update_channel` 判斷)。
    case updateChannel
    /// 推播「帶內容」`push.install`／`push.update_muted` 的 `include_preview`(raychiutw/purrdr.host#215;以 `welcome.features` 的 `push_preview` 判斷)。
    case pushPreview
    /// 推播「shell 指令完成」可單獨關閉 `push.install`／`push.update_muted` 的 `notify_shell_done`(raychiutw/purrdr.host#246;以 `welcome.features` 的 `push_shell_done` 判斷)。
    case pushShellDone
    /// 新裝置核准 `device_approvals.subscribe`／`device_approval.answer`(raychiutw/purrdr.host#205)。只用來說明「哪個功能需要更新」;能力名稱(`welcome.features` 的字串)只寫在 `DeviceApprovalFeature.name` 一處。
    case deviceApproval
    /// Pane 終端機重播 `pane.terminal.replay`(raychiutw/purrdr.host#202;`welcome.features` 的 `terminal_replay`)。
    case terminalReplay
    /// 截斷的工具結果分頁讀全文 `conversation.tool_output`(raychiutw/purrdr.host#200;`welcome.features` 的 `paged_tool_output`)。
    case pagedToolOutput
    /// 純終端機 Pane 的 shell 活動 `agents.list` 的 `panes[].shell_activity`(raychiutw/purrdr.host#203;`welcome.features` 的 `shell_activity`)。
    case shellActivity
    /// 中繼模式 `relay.status`／`install`／`remove` 與經中繼服務連線(raychiutw/purrdr.host#219;`welcome.features` 的 `relay_mode`)。
    case relayMode
    /// 主機檔案管理(spec #1131、#1134):瀏覽、下載、刪除、重新命名、移動、複製、編輯。與「主機取檔」(`fileFetch`)是兩種權限。
    /// 能力名稱**暫定,待 purrdr.host 協定確認**;只寫在 `capabilityName` 一處。
    case fileManagement
    /// 委派工具結果的結構化資訊 `toolResult.delegation`(raychiutw/purrdr.host#343;`welcome.features` 的 `delegation_info`)。沒有時委派卡不判斷完成與否。
    case delegationInfo
    /// 讀 Pane 的模型、effort、權限模式與可選項 `agent.controls`(raychiutw/purrdr.host#344、purrdr.ios#1401;`welcome.features` 的 `agent_controls`)。
    case agentControls
    /// Pane 終端機結束原因碼 `pane.terminal.closed.code`(raychiutw/purrdr.host#350;`welcome.features` 的 `pane_terminal_close_codes`)。沒有時不比對原文,請使用者更新主機服務。
    case paneTerminalCloseCodes
    /// 讀 Pane 畫面上由主機判讀的即時預覽與建議提示詞 `pane.screen_state`(raychiutw/purrdr.host#347、purrdr.ios#1401;`welcome.features` 的 `pane_screen_state`)。
    case paneScreenState
    /// 同一個請求的背景 agents 窗格與狀態列判讀(raychiutw/purrdr.host#348;`welcome.features` 的 `pane_screen_agents_status`)。
    case paneScreenAgentsStatus
    /// 由主機切換模型、effort、權限模式 `agent.controls.switch`(raychiutw/purrdr.host#345、purrdr.ios#1401;`welcome.features` 的 `agent_controls_switch`)。
    case agentControlsSwitch
    /// 其他對話來源的終端機照 app 要求的格數排,放開就還原(raychiutw/purrdr.host#521;`welcome.features` 的 `agent_terminal_fit`)。
    case agentTerminalFit
    /// Claude Code 工作中也能以 `agent.controls.switch` 切模型、effort、Ultracode(raychiutw/purrdr.host#428;`welcome.features` 的 `agent_controls_switch_working`)。沒有時工作中維持停用。
    case agentControlsSwitchWorking
    /// 由主機判斷並停止主回合或背景子代理 `agent.stop`(raychiutw/purrdr.host#429、purrdr.ios#1577;`welcome.features` 的 `agent_stop`)。沒有時維持 app 送 Esc。
    case agentStop
    /// 背景子 Agent 清單 `agent.background` 與只停一個 `agent.stop` 的 target `agent`(raychiutw/purrdr.host#549、purrdr.ios#1722;`welcome.features` 的 `agent_stop_one`)。
    case agentStopOne
    /// Ultracode 開關:`agent.controls` 的 `ultracode` 與 `agent.controls.switch` 的 `control: ultracode`(raychiutw/purrdr.host#360、purrdr.ios#1448;`welcome.features` 的 `agent_controls_ultracode`)。
    case agentControlsUltracode
    /// 沒有 hook 的 Pane,主機讀畫面判讀「需要你」後以 `agent_requests`(`source: screen`)送來(raychiutw/purrdr.host#346、purrdr.ios#1408;`welcome.features` 的 `screen_requests`)。
    case screenRequests
    /// `permission.completeness` 與畫面來源的 `screen_details`(raychiutw/purrdr.host#520、purrdr.ios#1702、#1703;`welcome.features` 的 `approval_completeness`)。
    case approvalCompleteness
    /// Agent 請求裡的提問 `kind: question`、`question.answer`(raychiutw/purrdr.host#151;`welcome.features` 的 `agent_questions`)。
    case agentQuestions
    /// `permission.answer` 的 `message` 當拒絕理由(raychiutw/purrdr.host#199;`welcome.features` 的 `deny_reason`)。
    case denyReason
    /// `sessions.list` 不帶 cwd:列整台主機最近、沒開著的 session(raychiutw/purrdr.host#412;`welcome.features` 的 `sessions_list_all`)。
    case sessionsListAll
    /// 新增聊天可選的模型與推理強度 `agent.launch_options`,以及 `agent.start` 的 `model`／`effort`(raychiutw/purrdr.host#413;`welcome.features` 的 `agent_launch_options`)。
    case agentLaunchOptions
    /// 代為安裝或啟動 herdr `herdr.setup`／`herdr.setup.status`(raychiutw/purrdr.host#432、ADR-0040;`welcome.features` 的 `herdr_setup`)。
    case herdrSetup
    /// 查 herdr 版本、代為更新與查進度 `herdr.update.check`／`herdr.update`／`herdr.update.status`(raychiutw/purrdr.host#575;`welcome.features` 的 `herdr_update`)。
    case herdrUpdate
    /// 其他對話來源:`hello.accepts_agent_sources` 之後的來源欄位與 `agent_sources.changed`(raychiutw/purrdr.host#438;`welcome.features` 的 `agent_sources`)。
    case agentSources
    /// 帶 `pane_id` 的 `usage.claude`／`usage.codex`:其他對話來源的聊天用的帳號(raychiutw/purrdr.host#522;`welcome.features` 的 `agent_source_usage`)。
    case agentSourceUsage
    /// 對其他對話來源的 Pane 送 `agent.controls` 與 `agent.controls.switch`(raychiutw/purrdr.host#523;`welcome.features` 的 `agent_source_controls`)。
    /// 只有 herdr 的 `agent_controls*` 旗標不代表其他來源也支援。
    case agentSourceControls
    /// 在其他對話來源新增專案對話、Bot、Bot 群組 `agent_source.projects`／`create_options`／`add_project`／`create`
    /// (raychiutw/purrdr.host#524;`welcome.features` 的 `agent_source_create`)。
    case agentSourceCreate
    /// 每個 ADE 的狀態與版本 `ade.status`(raychiutw/purrdr.host#509;`welcome.features` 的 `ade_status`)。
    case adeStatus
    /// 啟用 Agent `agent_activation.status`／`enable`／`disable`／`register`(raychiutw/purrdr.host#378、ADR-0033;`welcome.features` 的 `agent_activation`)。
    case agentActivation
    case pairedDeviceDetails

    /// `welcome.features` 有沒有宣告這項能力(沒登記能力名稱的功能一律 `false`)。
    public func isAdvertised(in features: [String]?) -> Bool {
        guard let name = capabilityName else { return false }
        return features?.contains(name) == true
    }

    /// 錯誤訊息用的名稱:有能力名稱用它,否則用 case 名稱。
    public var capabilityLabel: String { capabilityName ?? rawValue }

    /// `welcome.features` 裡的能力名稱;**這些字串只寫在這裡**(#1070),其他地方一律問它。
    /// 沒有登記的功能(版本門檻已統一、不靠能力判斷)是 `nil`。
    public var capabilityName: String? {
        switch self {
        case .terminalReplay: "terminal_replay"
        case .pagedToolOutput: "paged_tool_output"
        case .shellActivity: "shell_activity"
        case .relayMode: "relay_mode"
        // 暫定,待 purrdr.host 協定確認(#1134):確認後只改這一行。
        case .fileManagement: "file_management"
        case .pushPreview: "push_preview"
        case .pushShellDone: "push_shell_done"
        case .delegationInfo: "delegation_info"
        case .agentControls: "agent_controls"
        case .paneTerminalCloseCodes: "pane_terminal_close_codes"
        case .paneScreenState: "pane_screen_state"
        case .agentControlsSwitch: "agent_controls_switch"
        case .agentTerminalFit: "agent_terminal_fit"
        case .agentControlsSwitchWorking: "agent_controls_switch_working"
        case .agentStop: "agent_stop"
        case .agentStopOne: "agent_stop_one"
        case .agentControlsUltracode: "agent_controls_ultracode"
        case .screenRequests: "screen_requests"
        case .approvalCompleteness: "approval_completeness"
        case .agentRequests: "agent_requests"
        case .agentQuestions: "agent_questions"
        case .denyReason: "deny_reason"
        case .agentActivation: "agent_activation"
        case .agentSources: "agent_sources"
        case .agentSourceUsage: "agent_source_usage"
        case .agentSourceControls: "agent_source_controls"
        case .agentSourceCreate: "agent_source_create"
        case .adeStatus: "ade_status"
        case .herdrSetup: "herdr_setup"
        case .herdrUpdate: "herdr_update"
        case .pairedDeviceDetails: "paired_device_details"
        case .sessionsListAll: "sessions_list_all"
        case .agentLaunchOptions: "agent_launch_options"
        case .slashListContext: "slash_list_context"
        case .slashListAgents: "slash_list_agents"
        case .slashListSources: "slash_list_sources"
        case .deviceApproval: DeviceApprovalFeature.name
        case .paneScreenAgentsStatus: "pane_screen_agents_status"
        default: nil
        }
    }
}
