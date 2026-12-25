import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增對話的表單與資料夾瀏覽(行為規格 F3.1、F3.3;#18)。
@MainActor
@Suite("新增對話")
struct NewChatModelTests {
    static let bridge = HerdrCommand.bridge()

    static func listing(_ path: String, _ folders: [String]) -> NewChatFolderListing {
        NewChatFolderListing(path: path, folders: folders)
    }

    static func model(_ host: FakeHost) -> NewChatModel {
        NewChatModel(
            launcher: NewChatLauncher(client: HerdrClient(channel: host), folders: StubNewChatFolders()),
            folders: StubNewChatFolders())
    }

    static func herdrError(_ method: String, code: String, message: String) -> FakeReply {
        FakeReply(stdout: Data(#"{"id":"purrdr:\#(method)","error":{"code":"\#(code)","message":"\#(message)"}}"#.utf8) + [0x0A], trigger: .afterStdinLine)
    }

    // MARK: - 離開前確認(#621)

    @Test("有未送出的輸入(資料夾、名稱、第一則訊息)才要在離開前確認;空白不算")
    func unsentInputNeedsConfirmation() {
        let model = Self.model(FakeHost())
        #expect(!model.hasUnsentInput)
        model.message = "   \n"
        #expect(!model.hasUnsentInput, "只有空白不算輸入")
        for edit: (NewChatModel) -> Void in [{ $0.folder = "~/app" }, { $0.workspaceName = "w" }, { $0.tabName = "t" }, { $0.message = "fix it" }] {
            let fresh = Self.model(FakeHost())
            edit(fresh)
            #expect(fresh.hasUnsentInput)
        }
    }

    // MARK: - 資料夾瀏覽

    @Test("一開始列出家目錄;點資料夾進去;上一層回到上層，在 / 不能再往上")
    func browsesFolders() async {
        let folders = ScriptedNewChatFolders()
        await folders.expect("", Self.listing("/Users/demo", ["ledger", "notes"]))
        await folders.expect("/Users/demo/ledger", Self.listing("/Users/demo/ledger", []))
        await folders.expect("/Users/demo", Self.listing("/Users/demo", ["ledger", "notes"]))
        await folders.expect("/Users", Self.listing("/Users", ["demo"]))
        await folders.expect("/", Self.listing("/", ["Users"]))
        let picker = FolderPickerModel(folders: folders, start: nil)
        #expect(picker.state == .loading)
        #expect(!picker.canGoUp)

        await picker.load()
        #expect(picker.state == .loaded(NewChatFolderListing(path: "/Users/demo", folders: ["ledger", "notes"])))

        await picker.open("ledger")
        #expect(picker.state == .loaded(NewChatFolderListing(path: "/Users/demo/ledger", folders: [])))
        #expect(picker.chosenPath == "/Users/demo/ledger")

        await picker.goUp()
        await picker.goUp()
        await picker.goUp()
        #expect(picker.chosenPath == "/")
        #expect(!picker.canGoUp)
    }

    @Test("資料夾瀏覽的路徑麵包屑(比照檔案頁，實機回報 2026-11-20):家目錄以「~」開頭，點一段回到那一層")
    func pickerBreadcrumbs() async throws {
        let folders = ScriptedNewChatFolders()
        await folders.expect("", Self.listing("/Users/demo", ["ledger", "notes"]))
        await folders.expect("/Users/demo/ledger", Self.listing("/Users/demo/ledger", ["reports"]))
        await folders.expect("/Users/demo", Self.listing("/Users/demo", ["ledger", "notes"]))
        let picker = FolderPickerModel(folders: folders, start: nil)

        await picker.load()
        await picker.open("ledger")
        #expect(picker.breadcrumbs.map(\.title) == ["~", "ledger"])
        #expect(picker.breadcrumbs.first?.isHome == true)

        await picker.go(to: try #require(picker.breadcrumbs.first))
        #expect(picker.chosenPath == "/Users/demo")
        #expect(await folders.unmetExpectations.isEmpty)
    }

    @Test("讀取錯誤與空資料夾是不同狀態：錯誤有說明、重試同一個資料夾")
    func errorIsNotEmpty() async {
        let folders = ScriptedNewChatFolders()
        await folders.expect("~/gone", failure: NewChatFolderError.notFound("~/gone"))
        await folders.expect("~/gone", failure: NewChatFolderError.failed(exitCode: 1, stderr: "boom"))
        await folders.expect("~/gone", Self.listing("/Users/demo/gone", []))
        let picker = FolderPickerModel(folders: folders, start: "~/gone")

        await picker.load()
        guard case .failed(let notFound) = picker.state else { Issue.record("應該是錯誤"); return }
        #expect(notFound.text == String(localized: "This folder isn’t on the host, or you can’t open it."))
        #expect(picker.chosenPath == nil)

        await picker.load()
        guard case .failed(let message) = picker.state else {
            Issue.record("應該是錯誤，不是 \(picker.state)")
            return
        }
        #expect(!message.text.isEmpty)

        await picker.load()
        #expect(picker.state == .loaded(NewChatFolderListing(path: "/Users/demo/gone", folders: [])))
    }

    @Test("在 / 底下開資料夾不會變成 //x")
    func opensFromRoot() async {
        let folders = ScriptedNewChatFolders()
        await folders.expect("/", Self.listing("/", ["Users"]))
        await folders.expect("/Users", Self.listing("/Users", []))
        let picker = FolderPickerModel(folders: folders, start: "/")

        await picker.load()
        await picker.open("Users")

        #expect(picker.chosenPath == "/Users")
    }

    @Test("換資料夾時留著目前的清單,新的清單到了才換上(不閃成空白或灰條)")
    func keepsCurrentListingWhileOpening() async {
        let base = ScriptedNewChatFolders()
        await base.expect("", Self.listing("/Users/demo", ["ledger"]))
        await base.expect("/Users/demo/ledger", Self.listing("/Users/demo/ledger", []))
        let folders = HeldNewChatFolders(base)
        let picker = FolderPickerModel(folders: folders, start: nil)
        await picker.load()

        await folders.hold()
        let opening = Task { await picker.open("ledger") }
        await folders.waitUntilHeld()
        #expect(picker.state == .loaded(Self.listing("/Users/demo", ["ledger"])))
        #expect(picker.breadcrumbs.map(\.title) == ["~"])

        await folders.release()
        await opening.value
        #expect(picker.chosenPath == "/Users/demo/ledger")
    }

    @Test("換資料夾的途中不能按 ✓,讀完才可以選")
    func cannotConfirmWhileOpening() async {
        let base = ScriptedNewChatFolders()
        await base.expect("", Self.listing("/Users/demo", ["ledger"]))
        await base.expect("/Users/demo/ledger", Self.listing("/Users/demo/ledger", []))
        let folders = HeldNewChatFolders(base)
        let picker = FolderPickerModel(folders: folders, start: nil)
        await picker.load()
        #expect(picker.confirmablePath == "/Users/demo")

        await folders.hold()
        let opening = Task { await picker.open("ledger") }
        await folders.waitUntilHeld()
        #expect(picker.isLoading)
        #expect(picker.confirmablePath == nil)

        await folders.release()
        await opening.value
        #expect(picker.confirmablePath == "/Users/demo/ledger")
    }

    @Test("連點兩個資料夾:晚到的舊結果不會蓋掉後來選的")
    func lateResultIsDiscarded() async {
        let base = ScriptedNewChatFolders()
        await base.expect("", Self.listing("/Users/demo", ["ledger", "photos"]))
        await base.expect("/Users/demo/photos", Self.listing("/Users/demo/photos", []))
        await base.expect("/Users/demo/ledger", Self.listing("/Users/demo/ledger", []))
        let folders = HeldNewChatFolders(base)
        let picker = FolderPickerModel(folders: folders, start: nil)
        await picker.load()

        await folders.hold()
        let first = Task { await picker.open("ledger") }
        await folders.waitUntilHeld()
        await folders.letNewRequestsThrough()
        await picker.open("photos")
        #expect(picker.confirmablePath == "/Users/demo/photos")

        await folders.release()
        await first.value
        #expect(picker.confirmablePath == "/Users/demo/photos")
    }

    @Test("打不開的資料夾:路徑列停在那裡,可以往上一層離開")
    func canLeaveAFolderThatFailed() async {
        let folders = ScriptedNewChatFolders()
        await folders.expect("", Self.listing("/Users/demo", ["private"]))
        await folders.expect("/Users/demo/private", failure: DirectoryListError.unreadable)
        await folders.expect("/Users/demo", Self.listing("/Users/demo", ["private"]))
        let picker = FolderPickerModel(folders: folders, start: nil)
        await picker.load()
        await picker.open("private")

        #expect(picker.chosenPath == nil, "打不開的不能選")
        #expect(picker.breadcrumbs.map(\.title) == ["~", "private"])
        #expect(picker.canGoUp)
        await picker.goUp()
        #expect(picker.chosenPath == "/Users/demo")
    }

    // MARK: - 表單

    @Test("第一則訊息留空:照樣開始,不送出任何訊息,也沒有要放回輸入框的文字")
    func startsWithoutFirstMessage() async {
        let host = FakeHost()
        await host.expect(Self.bridge, reply: Self.reply(Self.created))
        await host.expect(Self.bridge, reply: Self.reply(#"{"id":"purrdr:agent.start","result":{"type":"agent_started","agent":{"pane_id":"w4:p1"},"argv":["claude"]}}"#))
        let model = Self.model(host)
        model.folder = "~/ledger"

        #expect(await model.start() == CreatedWorkspace(workspaceID: "w4", rootPaneID: "w4:p1"))
        #expect(model.unsentMessage == nil)
        #expect(await host.executions.count == 2)
    }

    @Test("主機回同名錯誤:說明白話,不把主機的英文原文給使用者")
    func nameTakenIsPlainLanguage() async {
        let host = FakeHost()
        await host.expect(Self.bridge, reply: Self.reply(Self.created))
        await host.expect(Self.bridge, reply: Self.herdrError(
            "agent.start", code: "agent_name_taken", message: "agent name ray is already used; candidates: terminal_id=t1"))
        let model = Self.model(host)
        model.folder = "~/ledger"

        #expect(await model.start() == nil)
        #expect(model.error == String(localized: "Another agent on the host is using the same name. Try again."))
    }

    static let created = #"{"id":"purrdr:workspace.create","result":{"type":"workspace_created","workspace":{"workspace_id":"w4","number":4,"label":"ledger","focused":false,"pane_count":1,"tab_count":1,"active_tab_id":"w4:t1","agent_status":"unknown"},"tab":{"tab_id":"w4:t1","workspace_id":"w4","number":1,"label":"1","focused":false,"pane_count":1,"agent_status":"unknown"},"root_pane":{"pane_id":"w4:p1","terminal_id":"term_0009","workspace_id":"w4","tab_id":"w4:t1","focused":false,"agent_status":"unknown","revision":0}}}"#

    static func reply(_ json: String) -> FakeReply {
        FakeReply(stdout: Data(json.utf8) + [0x0A], trigger: .afterStdinLine)
    }

    @Test("預設 Claude Code(#272,原型):有資料夾就能開始,第一則訊息可以留空")
    func defaults() {
        let model = Self.model(FakeHost())

        #expect(model.agent == .claude)
        #expect(!model.canStart)
        model.folder = "~/ledger"
        #expect(model.canStart, "第一則訊息可以之後再打")
        model.message = "Fix the CSV quoting"
        #expect(model.canStart)
        model.folder = "  "
        #expect(!model.canStart, "沒有資料夾不能開始")
    }

    @Test("開始：建立 workspace(名稱由 herdr 用資料夾名)、以 agent 自己的權限設定啟動，就緒後送出第一則訊息")
    func startsAndSendsFirstMessage() async throws {
        let host = FakeHost()
        await host.expect(Self.bridge, reply: Self.reply(Self.created))
        await host.expect(Self.bridge, reply: Self.reply(#"{"id":"purrdr:agent.start","result":{"type":"agent_started","agent":{"pane_id":"w4:p1"},"argv":["claude"]}}"#))
        await host.expect(Self.bridge, reply: Self.reply(#"{"id":"purrdr:agent.prompt","result":{"type":"agent_prompted","delivery":"submitted"}}"#))
        let model = Self.model(host)
        model.folder = " ~/ledger "
        model.message = " Fix the CSV quoting "

        let workspace = await model.start()

        #expect(workspace == CreatedWorkspace(workspaceID: "w4", rootPaneID: "w4:p1"))
        #expect(model.error == nil)
        #expect(model.unsentMessage == nil)
        #expect(!model.isStarting)
        let executions = await host.executions
        #expect(try !executions.element(at: 0).stdinText.contains("label"))
        #expect(try !executions.element(at: 1).stdinText.contains("permission-mode"))
        #expect(try executions.element(at: 2).stdinText.contains(#""method":"agent.prompt""#))
        #expect(try executions.element(at: 2).stdinText.contains(#""text":"Fix the CSV quoting""#))
        #expect(try executions.element(at: 2).stdinText.contains(#""target":"w4:p1""#))
    }

    @Test("agent 停在啟動問題(例如資料夾信任):不送第一則訊息，留給聊天的輸入框")
    func keepsMessageWhenAgentNotReady() async {
        let host = FakeHost()
        await host.expect(Self.bridge, reply: Self.reply(Self.created))
        await host.expect(Self.bridge, reply: Self.herdrError("agent.start", code: "agent_not_ready", message: "trust prompt"))
        let model = Self.model(host)
        model.folder = "~/ledger"
        model.message = "Fix the CSV quoting"

        let workspace = await model.start()

        #expect(workspace == CreatedWorkspace(workspaceID: "w4", rootPaneID: "w4:p1"))
        #expect(model.unsentMessage == "Fix the CSV quoting")
        #expect(await host.executions.count == 2, "不該送 agent.prompt")
    }

    @Test("沒送出的第一則訊息放進新聊天的輸入框(草稿)")
    func unsentMessageBecomesDraft() {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: { _, _, _ in InertHostChannel() })
        hosts.enterDemoMode()
        let route = ChatRoute(host: .demo, paneID: "w4:p1")

        hosts.member(for: route.host).keepDraft("Fix the CSV quoting", paneID: route.paneID)

        #expect(hosts.member(for: route.host).conversation(route, sessionID: nil).draft == "Fix the CSV quoting")
    }

    @Test("名稱欄位:填了的 workspace 與 tab 名稱(去頭尾空白)交給主機;留空時不帶")
    func namesAreOptional() async {
        let host = FakeHost()
        await host.expect(Self.bridge, reply: Self.reply(Self.created))
        await host.expect(Self.bridge, reply: Self.reply(#"{"id":"purrdr:tab.rename","result":{"type":"ok"}}"#))
        await host.expect(Self.bridge, reply: Self.reply(#"{"id":"purrdr:agent.start","result":{"type":"agent_started","agent":{"pane_id":"w4:p1"},"argv":["claude"]}}"#))
        let model = Self.model(host)
        model.folder = "~/ledger"
        model.message = "Hi"
        model.workspaceName = "  Tax  "
        model.tabName = " Draft "
        _ = await model.start()
        let sent = await host.executions.map(\.stdinText)
        #expect(sent.contains { $0.contains(#""label":"Tax""#) && $0.contains("workspace.create") })
        #expect(sent.contains { $0.contains(#""label":"Draft""#) && $0.contains("tab.rename") })

        let plain = FakeHost()
        await plain.expect(Self.bridge, reply: Self.reply(Self.created))
        await plain.expect(Self.bridge, reply: Self.reply(#"{"id":"purrdr:agent.start","result":{"type":"agent_started","agent":{"pane_id":"w4:p1"},"argv":["claude"]}}"#))
        let blank = Self.model(plain)
        blank.folder = "~/ledger"
        blank.message = "Hi"
        blank.workspaceName = "   "
        _ = await blank.start()
        let blankSent = await plain.executions.map(\.stdinText)
        #expect(!blankSent.contains { $0.contains("tab.rename") || $0.contains(#""label""#) })
    }

    @Test("主機上沒有這個資料夾：說明並建議用資料夾瀏覽")
    func missingFolderMessage() async {
        let host = FakeHost()
        let model = Self.model(host)
        model.folder = "~/nope"

        model.message = "Fix the CSV quoting"
        #expect(await model.start() == nil)
        #expect(model.error == String(localized: "There’s no such folder on the host. Check the location, or choose a folder on the host."))
    }

    @Test("Demo 主機拒絕建立 workspace:說明要用自己的主機(翻譯過的文字，不是 herdr 原文)")
    func demoRejection() async {
        let host = FakeHost()
        await host.expect(Self.bridge, reply: Self.herdrError("workspace.create", code: "demo_unsupported", message: "raw"))
        let model = Self.model(host)
        model.folder = "~/ledger"

        model.message = "Fix the CSV quoting"
        #expect(await model.start() == nil)
        #expect(model.error == String(localized: "The Demo host can’t start new chats. Add your own host to try this."))
    }

    @Test("Agent 還沒就緒就結束(#745):說明沒有啟動、可重試，附上主機畫面的最後 6 行")
    func agentExitedMessageShowsTheScreenTail() {
        let screen = (1...10).map { "line \($0)" }.joined(separator: "\n")

        let message = NewChatModel.message(for: NewChatLaunchError.agentExited(screen: screen))

        #expect(message == "The agent quit before it was ready. Try again, or check the host’s terminal. It shows:\nline 5\nline 6\nline 7\nline 8\nline 9\nline 10")
    }

    @Test("Agent 還沒就緒就結束但讀不到畫面：只說明沒有啟動、可重試")
    func agentExitedWithoutScreen() {
        #expect(NewChatModel.message(for: NewChatLaunchError.agentExited(screen: ""))
            == "The agent quit before it was ready. Try again, or check the host’s terminal.")
    }

    @Test("其他 herdr 錯誤:先說白話,再附主機回報的原文")
    func otherHerdrErrorKeepsMessage() async {
        let host = FakeHost()
        await host.expect(Self.bridge, reply: Self.herdrError("workspace.create", code: "something", message: "herdr says no"))
        let model = Self.model(host)
        model.folder = "~/ledger"

        model.message = "Fix the CSV quoting"
        #expect(await model.start() == nil)
        #expect(model.error == String(localized: "Couldn’t start this on the host. It says:\n\("herdr says no")"))
    }

    @Test("從資料夾瀏覽挑的資料夾填進表單;瀏覽從表單目前的資料夾開始")
    func choosingFolderFillsForm() {
        let model = Self.model(FakeHost())
        model.folder = "~/ledger"

        #expect(model.makeFolderPicker().startPath == "~/ledger")
        model.choose("/Users/demo/notes")
        #expect(model.folder == "/Users/demo/notes")

        model.folder = ""
        #expect(model.makeFolderPicker().startPath == nil)
    }
}
