import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 變更頁的評論送給 Agent(#310):經聊天的送出管線，輸入框裡打到一半的字不受影響。
@MainActor
@Suite("對話送出評論")
struct ConversationReviewTests {
    static let review = "README.md:3\n> +New.\n改成 New"

    static func opened(steps: [any SendStep], git: (any GitChangesReading)? = nil) async throws -> ConversationSendTests.Setup {
        try await ConversationSendTests.opened { client, transcripts, drafts in
            ConversationModel(
                client: client, transcripts: transcripts, paneID: ConversationSendTests.paneID,
                knownSessionID: ConversationModelTests.sessionID, cache: InMemoryConversationCache(),
                clock: TestClock().clock, drafts: drafts, sendStages: SendStages(custom: steps),
                links: .init(gitChanges: git))
        }
    }

    @Test("評論經送出管線送出，輸入框的草稿留著")
    func reviewGoesThroughPipeline() async throws {
        var seen: [String] = []
        let setup = try await Self.opened(steps: [SendStepClosure { prompt, _ in
            seen.append(prompt.text)
            return .proceed(prompt)
        }])
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.snapshot())
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.delivered)
        setup.model.draft = "還沒打完"

        #expect(setup.model.canSendReview)
        await setup.model.sendReview(Self.review, sessionID: ConversationModelTests.sessionID)?.value

        #expect(seen == [Self.review])
        let prompts = await ConversationSendTests.promptRequests(setup)
        #expect(prompts.count == 1)
        #expect(prompts.first?.contains("改成 New") == true)
        #expect(setup.model.echoes.map(\.text) == [Self.review])
        #expect(setup.model.draft == "還沒打完")
    }

    @Test("管線擋下(例如機密偵測取消):評論放回輸入框，接在原本的草稿前面")
    func haltedReviewReturnsToDraft() async throws {
        let setup = try await Self.opened(steps: [SendStepClosure { _, _ in .halt(SendHalt(restoresDraft: true)) }])
        setup.model.draft = "還沒打完"

        await setup.model.sendReview(Self.review, sessionID: ConversationModelTests.sessionID)?.value

        #expect(await ConversationSendTests.promptRequests(setup).isEmpty)
        #expect(setup.model.draft == Self.review + "\n還沒打完")
    }

    @Test("有 git 讀取且知道 Agent 的工作目錄才開得了變更頁")
    func changesNeedReaderAndWorkingDirectory() async throws {
        let setup = try await Self.opened(steps: [])
        #expect(setup.model.makeChanges() == nil)

        let reader = FakeGitChanges(status: GitWorkingTreeStatus(branch: nil, files: []), diffs: GitDiffSet(files: [], truncated: false))
        let withGit = try await Self.opened(steps: [], git: reader)
        let changes = try #require(withGit.model.makeChanges())

        await changes.load()
        // 變更清單與 diff 並行讀取(`async let`),送達順序不固定(#324):只檢查兩個請求都帶 Agent 的工作目錄。
        let requests = await reader.requests
        var cwds: [String] = []
        for request in requests {
            switch request {
            case .status(let cwd): cwds.append(cwd)
            case .diff(let cwd, _): cwds.append(cwd)
            }
        }
        #expect(requests.contains { if case .status = $0 { true } else { false } }, "沒有讀變更清單")
        #expect(cwds.count == 2 && cwds.allSatisfy { $0.hasPrefix("/") })
        #expect(changes.canSendReview)
    }

    @Test("還有沒送出的評論時,離開變更頁再進來是同一份")
    func changesKeepUnsentComments() async throws {
        let git = FakeGitChanges(
            status: GitWorkingTreeStatus(branch: nil, files: []), diffs: GitDiffSet(files: [], truncated: false))
        let setup = try await Self.opened(steps: [], git: git)
        let first = try #require(setup.model.makeChanges())
        first.setComment("改", on: try GitDiffLines.parse("@@ -1 +1 @@\n+a\n").element(at: 1), in: "a")

        let again = try #require(setup.model.makeChanges())

        #expect(again === first)
        #expect(again.phase == .loading)
        #expect(again.comments.count == 1)
    }

    @Test("換了 Agent session:舊評論留著、標成對話已經換了、不能送;刪光後再開是新的一份")
    func newSessionKeepsCommentsUnsendable() async throws {
        let git = FakeGitChanges(
            status: GitWorkingTreeStatus(branch: nil, files: []), diffs: GitDiffSet(files: [], truncated: false))
        let setup = try await Self.opened(steps: [], git: git)
        let first = try #require(setup.model.makeChanges())
        first.setComment("改", on: try GitDiffLines.parse("@@ -1 +1 @@\n+a\n").element(at: 1), in: "a")
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.snapshot {
            $0["agent_session"] = ["source": "herdr:claude", "agent": "claude", "kind": "id", "value": "00000000-0000-0000-0000-0000000000ff"]
        })
        await setup.model.poll()

        let second = try #require(setup.model.makeChanges())
        #expect(second === first)
        #expect(second.comments.count == 1)
        #expect(second.isConversationChanged)
        #expect(!second.canSendReview)
        // 寫了也送不出去,所以不收新的評論。
        second.setComment("新的", on: try GitDiffLines.parse("@@ -1 +1 @@\n+b\n").element(at: 1), in: "b")
        #expect(second.comments.map(\.body) == ["改"])

        second.comments.forEach { second.updateComment(id: $0.id, body: "") }
        let third = try #require(setup.model.makeChanges())
        #expect(third !== first)
    }

    @Test("換了工作資料夾:舊評論留著、不能送")
    func newWorkingFolderKeepsCommentsUnsendable() async throws {
        let (setup, changes) = try await Self.commenting()
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.snapshot {
            $0["cwd"] = "/Users/demo/Projects/elsewhere"
            $0["foreground_cwd"] = "/Users/demo/Projects/elsewhere"
        })
        await setup.model.poll()

        let again = try #require(setup.model.makeChanges())

        #expect(again === changes)
        #expect(again.comments.count == 1)
        #expect(again.isConversationChanged)
        #expect(!again.canSendReview)
    }

    @Test("聊天不能送出時不收下評論")
    func rejectsReviewWithoutTarget() async throws {
        let setup = try await ConversationSendTests.setup()

        #expect(!setup.model.canSendReview)
        #expect(setup.model.sendReview(Self.review, sessionID: ConversationModelTests.sessionID) == nil)
    }

    static let otherSession = "00000000-0000-0000-0000-0000000000ff"

    /// 開著變更頁、寫好一則評論;主機上的差異沒變。
    private static func commenting() async throws -> (ConversationSendTests.Setup, ChangesModel) {
        let hunks = "@@ -1 +1,2 @@\n keep()\n+added()\n"
        let git = FakeGitChanges(
            status: GitWorkingTreeStatus(branch: nil, files: []),
            diffs: GitDiffSet(files: [GitFileDiff(path: "a", kind: .modified, content: .hunks(hunks))], truncated: false))
        let setup = try await opened(steps: [], git: git)
        let changes = try #require(setup.model.makeChanges())
        changes.setComment("改", on: try GitDiffLines.parse(hunks).element(at: 2), in: "a")
        return (setup, changes)
    }

    private static func switchedSnapshot() -> FakeReply {
        ConversationSendTests.snapshot {
            $0["agent_session"] = ["source": "herdr:claude", "agent": "claude", "kind": "id", "value": otherSession]
        }
    }

    @Test("變更頁開著時聊天讀到新的 session:不能送、評論留著")
    func polledSessionChangeBlocksReview() async throws {
        let (setup, changes) = try await Self.commenting()
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: Self.switchedSnapshot())
        await setup.model.poll()

        #expect(!changes.canSendReview)
        #expect(await changes.prepareReview() == nil)
        #expect(changes.reviewAsIs() == nil)
        #expect(changes.comments.count == 1)
    }

    @Test("變更頁蓋住聊天、沒有輪詢時換了 session:確認時重讀,不送")
    func unpolledSessionChangeBlocksReview() async throws {
        let (setup, changes) = try await Self.commenting()
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: Self.switchedSnapshot())

        #expect(await changes.prepareReview() == nil)

        #expect(!changes.canSendReview)
        #expect(changes.comments.count == 1)
    }

    @Test("別的對話的評論聊天不收")
    func rejectsReviewFromAnotherSession() async throws {
        let setup = try await Self.opened(steps: [])

        #expect(setup.model.sendReview(Self.review, sessionID: Self.otherSession) == nil)
    }

    @Test("交出去之後、送出前換了 session:主機的新鮮快照擋下,不送給新對話")
    func sessionSwitchDuringDeliveryDoesNotSend() async throws {
        let setup = try await Self.opened(steps: [])
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: Self.switchedSnapshot())

        await setup.model.sendReview(Self.review, sessionID: ConversationModelTests.sessionID)?.value

        #expect(await ConversationSendTests.promptRequests(setup).isEmpty)
        #expect(setup.model.draft == Self.review)
    }

    @Test("「照樣送出」也先確認對話沒換")
    func sendAnywayRereadsSession() async throws {
        let (setup, changes) = try await Self.commenting()
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: Self.switchedSnapshot())
        var sent: [ChangesModel.PreparedReview?] = []

        changes.startSendAnyway { sent.append($0) }
        await changes.reviewCheck?.value

        #expect(sent == [nil])
        #expect(changes.isConversationChanged)
        #expect(changes.comments.count == 1)
    }

    // MARK: - 更多選單的 Git 變更項目(#381)

    @Test("Git 變更項目:沒有 git 讀取時停用，原因是這個連線讀不了")
    func gitMenuUnavailableWithoutReader() async throws {
        let setup = try await Self.opened(steps: [])
        await setup.model.refreshGitMenu()
        #expect(setup.model.gitMenu == .unavailable(.unsupported))
    }

    @Test("Git 變更項目:讀到清單後可用，帶分支與檔案數")
    func gitMenuAvailableShowsBranchAndCount() async throws {
        let setup = try await Self.opened(steps: [], git: FakeGitChanges(
            status: GitWorkingTreeStatus(branch: "fix/composer", files: [
                GitChange(path: "a", kind: .modified), GitChange(path: "b", kind: .added), GitChange(path: "c", kind: .untracked),
            ]),
            diffs: GitDiffSet(files: [], truncated: false)))
        await setup.model.refreshGitMenu()
        #expect(setup.model.gitMenu == .available(branch: "fix/composer", fileCount: 3))
    }

    @Test("Git 變更項目:不是 Git 資料夾時停用並說明原因")
    func gitMenuNotRepository() async throws {
        let setup = try await Self.opened(steps: [], git: FakeGitChanges(failing: GitChangesError.notGitRepository))
        await setup.model.refreshGitMenu()
        #expect(setup.model.gitMenu == .unavailable(.notGitRepository))
    }

    @Test("Git 變更項目:暫時讀不到(網路等)不停用，維持可點")
    func gitMenuTransientFailureStaysEnabled() async throws {
        let setup = try await Self.opened(steps: [], git: FakeGitChanges(failing: HostServiceError.connectionLost))
        await setup.model.refreshGitMenu()
        #expect(setup.model.gitMenu == .checking)
        #expect(setup.model.gitMenu.isEnabled)
    }
}
