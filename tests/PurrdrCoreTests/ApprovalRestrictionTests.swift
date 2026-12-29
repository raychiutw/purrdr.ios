import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 核准內容有看不見的字元時(#1704):提醒、收起放行選項,只留拒絕。
@MainActor
@Suite("核准的放行限制")
struct ApprovalRestrictionTests {
    typealias Option = HostServiceProtocol.PermissionOption

    nonisolated private static let hidden = "a\u{200B}b"

    nonisolated private static func content(
        toolName: String = "Bash", input: String = "{}", preview: String? = "ls", folder: String? = nil, options: [Option] = []
    ) -> HostServiceProtocol.PermissionContent {
        .init(
            toolName: toolName, toolInputJson: input, options: options,
            preview: preview.map { .init(state: .found, kind: .command, text: $0, workingDirectory: folder) })
    }

    struct FieldCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var content: HostServiceProtocol.PermissionContent
        var source: HostServiceProtocol.AgentRequestSource?
        var restricted: Bool
    }

    nonisolated static let fields: [FieldCase] = [
        .init(testDescription: "乾淨", content: content(), source: nil, restricted: false),
        .init(testDescription: "工具名稱", content: content(toolName: hidden), source: nil, restricted: true),
        .init(testDescription: "預覽內容", content: content(preview: hidden), source: nil, restricted: true),
        .init(testDescription: "工作資料夾", content: content(folder: hidden), source: nil, restricted: true),
        .init(testDescription: "選項名稱", content: content(options: [.init(index: 0, suggestionJson: "{}", label: hidden)]), source: .screen, restricted: true),
        .init(testDescription: "選項說明", content: content(options: [.init(index: 0, suggestionJson: "{}", description: hidden)]), source: nil, restricted: true),
        .init(
            testDescription: "建議規則組出的選項標題",
            content: content(options: [.init(index: 0, suggestionJson: "{\"type\":\"addRules\",\"rules\":[{\"toolName\":\"Bash\",\"ruleContent\":\"ls\\u200b\"}]}")]),
            source: nil, restricted: true),
        .init(testDescription: "其他來源展開的完整內容", content: content(input: hidden), source: .agentSource, restricted: true),
        .init(testDescription: "畫面上看不到的工具輸入不解讀", content: content(input: hidden), source: nil, restricted: false),
    ]

    @Test("畫面上顯示的每一段文字都檢查", arguments: fields)
    func shownTextIsChecked(_ row: FieldCase) {
        let restriction = ApprovalRestriction(row.content, source: row.source, advertisesCompleteness: nil)

        #expect(restriction.reasons == (row.restricted ? [.invisibleCharacters] : []))
    }

    struct ContentCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var completeness: HostServiceProtocol.ApprovalCompleteness?
        var source: HostServiceProtocol.AgentRequestSource?
        var toolName = "Bash"
        var state: HostServiceProtocol.StructuredReadingState?
        var input = "{}"
        var preview: String?
        var details: HostServiceProtocol.ApprovalScreenDetails?
        var advertises: Bool?
        var reasons: [ApprovalWithholdingReason]
    }

    nonisolated static let contents: [ContentCase] = [
        .init(testDescription: "看得到全部", completeness: .complete, source: .screen, details: .init(question: "Trust?"), reasons: []),
        .init(testDescription: "主機讀不到", completeness: .missing, source: .screen, details: .init(question: "Proceed?"), reasons: [.unreadContent]),
        .init(testDescription: "hook 來源讀不到", completeness: .missing, source: nil, preview: "ls", reasons: [.unreadContent]),
        .init(testDescription: "不認得的完整程度", completeness: .unrecognized, source: nil, preview: "ls", reasons: [.incompleteContent]),
        .init(testDescription: "舊主機的畫面請求什麼都沒給", source: .screen, reasons: [.unreadContent]),
        .init(testDescription: "畫面欄位全是空字串", source: .screen, details: .init(question: ""), reasons: [.unreadContent]),
        .init(testDescription: "主機說完整,畫面請求卻什麼都沒給", completeness: .complete, source: .screen, advertises: true, reasons: [.unreadContent]),
        .init(testDescription: "主機說完整,hook 請求沒有預覽可顯示", completeness: .complete, source: nil, advertises: true, reasons: [.unreadContent]),
        .init(testDescription: "沒有參數的工具:工具名稱就是全部", completeness: .complete, source: nil, state: HostServiceProtocol.StructuredReadingState.none, reasons: []),
        .init(testDescription: "沒有參數又沒有工具名稱", completeness: .complete, source: nil, toolName: "", state: HostServiceProtocol.StructuredReadingState.none, reasons: [.unreadContent]),
        .init(testDescription: "畫面請求的工具名稱只是標題,不算內容", completeness: .complete, source: .screen, state: HostServiceProtocol.StructuredReadingState.none, reasons: [.unreadContent]),
        .init(testDescription: "舊主機的 hook 請求不變", source: nil, reasons: []),
        .init(testDescription: "舊主機的其他來源不變", source: .agentSource, reasons: []),
        .init(testDescription: "hook 預覽被截短", completeness: .truncated, source: nil, preview: "ls…", reasons: [.incompleteContent]),
        .init(testDescription: "畫面內容被收合", completeness: .truncated, source: .screen, details: .init(content: "… +3 lines"), reasons: [.incompleteContent]),
        .init(testDescription: "有一部分在畫面外", completeness: .offscreen, source: .screen, details: .init(content: "x"), reasons: [.incompleteContent]),
        .init(testDescription: "完整內容剛好以刪節號結尾", completeness: .complete, source: nil, preview: "echo …", reasons: []),
        .init(testDescription: "其他來源截短但看得到全文", completeness: .truncated, source: .agentSource, input: "全部內容", preview: "全部…", reasons: []),
        .init(testDescription: "其他來源截短又沒有全文", completeness: .truncated, source: .agentSource, input: "", preview: "全部…", reasons: [.incompleteContent]),
        .init(testDescription: "其他來源的原文就是預覽", completeness: .truncated, source: .agentSource, input: "全部…", preview: "全部…", reasons: [.incompleteContent]),
        .init(testDescription: "其他來源讀不到不因全文放行", completeness: .missing, source: .agentSource, input: "x", reasons: [.unreadContent]),
        .init(testDescription: "舊主機明確不送完整程度", source: .screen, advertises: false, reasons: [.hostOutdated]),
        .init(testDescription: "舊主機但有預覽可看", source: .screen, preview: "ls", advertises: false, reasons: []),
        .init(testDescription: "舊主機的 hook 請求沒有畫面", source: nil, advertises: false, reasons: []),
        .init(testDescription: "新主機的畫面請求什麼都沒給", source: .screen, advertises: true, reasons: [.unreadContent]),
    ]

    @Test("主機沒說要做什麼、或完整程度看不懂時收起放行", arguments: contents)
    func unreadContent(_ row: ContentCase) {
        var content = Self.content(toolName: row.toolName, input: row.input, preview: row.preview)
        if let state = row.state { content.preview = .init(state: state) }
        content.completeness = row.completeness
        content.screenDetails = row.details

        #expect(ApprovalRestriction(content, source: row.source, advertisesCompleteness: row.advertises).reasons == row.reasons)
    }

    @Test("畫面欄位的每一段文字都檢查看不見的字元", arguments: [
        HostServiceProtocol.ApprovalScreenDetails(question: hidden), .init(summary: hidden), .init(content: hidden), .init(note: hidden),
    ])
    func screenDetailsAreChecked(_ details: HostServiceProtocol.ApprovalScreenDetails) {
        var content = Self.content(preview: nil)
        content.completeness = .complete
        content.screenDetails = details

        #expect(ApprovalRestriction(content, source: .screen, advertisesCompleteness: nil).reasons == [.invisibleCharacters])
    }

    @Test("固定按鈕代表的畫面選項:第一個不會被記住的 allow 與 deny;其他來源沒有")
    func fixedOptions() {
        let content = Self.content(options: Self.options)

        #expect(content.fixedOption(.allow, source: .screen)?.index == 0)
        #expect(content.fixedOption(.deny, source: .screen)?.index == 2)
        #expect(content.fixedOption(.allow, source: nil) == nil)
    }

    nonisolated private static let options: [Option] = [
        .init(index: 0, suggestionJson: "{}", label: "Yes", semantic: .allow),
        .init(index: 1, suggestionJson: "{}", label: "Always", semantic: .allow, persistent: true),
        .init(index: 2, suggestionJson: "{}", label: "No", semantic: .deny, acceptsText: true),
        .init(index: 3, suggestionJson: "{}", label: "Never", semantic: .deny, persistent: true),
        .init(index: 4, suggestionJson: "{}", label: "Other", semantic: .other),
        .init(index: 5, suggestionJson: "{}", label: "Suggestion"),
    ]

    struct ChoiceCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var choice: PermissionChoice
        var permitted: Bool
    }

    nonisolated static let choices: [ChoiceCase] = [
        .init(testDescription: "允許一次", choice: .allowOnce, permitted: false),
        .init(testDescription: "拒絕", choice: .deny, permitted: true),
        .init(testDescription: "拒絕並說明", choice: .denyWithReason("no"), permitted: true),
        .init(testDescription: "放行選項", choice: .option(0), permitted: false),
        .init(testDescription: "記住的放行", choice: .option(1), permitted: false),
        .init(testDescription: "拒絕選項", choice: .option(2), permitted: true),
        .init(testDescription: "拒絕選項附文字", choice: .optionWithText(2, "x"), permitted: true),
        .init(testDescription: "放行選項附文字", choice: .optionWithText(0, "x"), permitted: false),
        .init(testDescription: "other", choice: .option(4), permitted: false),
        .init(testDescription: "沒有語意的建議", choice: .option(5), permitted: false),
        .init(testDescription: "不存在的選項", choice: .option(9), permitted: false),
    ]

    @Test("受限時只有拒絕類的回答可以送", arguments: choices)
    func restrictedChoices(_ row: ChoiceCase) {
        let restriction = ApprovalRestriction(Self.content(preview: Self.hidden, options: Self.options), source: .screen, advertisesCompleteness: nil)

        #expect(restriction.permits(row.choice) == row.permitted)
    }

    @Test("沒受限時什麼都能送", arguments: choices)
    func unrestrictedChoices(_ row: ChoiceCase) {
        #expect(ApprovalRestriction(Self.content(options: Self.options), source: .screen, advertisesCompleteness: nil).permits(row.choice))
    }

    @Test("受限時不列固定的允許一次,另列的選項只剩拒絕")
    func restrictedButtons() {
        let restricted = ApprovalRestriction(Self.content(preview: Self.hidden, options: Self.options), source: .screen, advertisesCompleteness: nil)
        let free = ApprovalRestriction(Self.content(options: Self.options), source: .screen, advertisesCompleteness: nil)

        #expect(!restricted.showsAllowOnce)
        #expect(restricted.listedOptions.map(\.index) == [3])
        #expect(free.showsAllowOnce)
        #expect(free.listedOptions.map(\.index) == [1, 3, 4, 5])
    }

    @Test("model:受限的核准不送放行,拒絕照送")
    func modelRefusesToSendApproval() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) == 0 }
        var request = AgentRequestBoardTests.permission("a", pane: "w1:p6")
        request.permission = Self.content(preview: Self.hidden)
        host.push(.snapshot([request]))
        try await pollWhile { !model.isLive }

        #expect(await model.answer(.allowOnce, forPane: "w1:p6") == .approvalWithheld)
        #expect(host.answers.withLock { $0.isEmpty })
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        #expect(await model.answer(.deny, forPane: "w1:p6") == .sent)
        #expect(host.answers.withLock { $0.map(\.choice) } == [.deny])
    }

    @Test("model:舊主機的畫面請求請使用者更新,卡片與送出用同一份規則", arguments: [
        (features: ["agent_requests"], reason: ApprovalWithholdingReason.hostOutdated),
        (features: ["agent_requests", "approval_completeness"], reason: .unreadContent),
    ])
    func modelUsesHostCapability(_ row: (features: [String], reason: ApprovalWithholdingReason)) async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(features: row.features)
        let model = AgentRequestsModel(host: host)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) == 0 }
        var request = AgentRequestBoardTests.permission("a", pane: "w1:p6")
        request.permission = Self.content(preview: nil, options: Self.options)
        request.source = .screen
        host.push(.snapshot([request]))
        try await pollWhile { !model.isLive }

        #expect(model.restriction(Self.content(preview: nil), source: .screen).reasons == [row.reason])
        #expect(await model.answer(.allowOnce, forPane: "w1:p6") == .approvalWithheld)
        #expect(await model.answer(.denyWithReason("no"), forPane: "w1:p6") == .sent)
    }

    @Test("舊主機同時缺拒絕理由與完整程度:更新主機服務的連結只出現一次", arguments: [
        (features: ["agent_requests"], hasContent: false, warning: true, denyHint: false),
        (features: ["agent_requests"], hasContent: true, warning: false, denyHint: true),
        (features: ["agent_requests", "deny_reason"], hasContent: false, warning: true, denyHint: false),
    ])
    func updateLinkAppearsOnce(_ row: (features: [String], hasContent: Bool, warning: Bool, denyHint: Bool)) async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(features: row.features)
        let link = try #require(URL(string: "purrdr://settings/host/1"))
        let model = AgentRequestsModel(host: host, hostSettingsURL: link)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) == 0 }
        host.push(.snapshot([]))
        try await pollWhile { !model.isLive }
        let restriction = model.restriction(Self.content(preview: row.hasContent ? "ls" : nil), source: .screen)

        #expect((model.warningUpdateLink(for: restriction) == link) == row.warning)
        #expect((model.denyReasonUpdateLink(for: restriction) == link) == row.denyHint)
    }

    struct QuestionCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var question: HostServiceProtocol.Question
        var hidden: Bool
    }

    nonisolated static let questions: [QuestionCase] = [
        .init(testDescription: "乾淨", question: .init(question: "Q", header: "H", options: [.init(label: "甲")], multiSelect: false), hidden: false),
        .init(testDescription: "題目", question: .init(question: hidden, options: [], multiSelect: false), hidden: true),
        .init(testDescription: "標頭", question: .init(question: "Q", header: hidden, options: [], multiSelect: false), hidden: true),
        .init(testDescription: "選項", question: .init(question: "Q", options: [.init(label: hidden)], multiSelect: false), hidden: true),
        .init(testDescription: "選項說明", question: .init(question: "Q", options: [.init(label: "甲", description: hidden)], multiSelect: false), hidden: true),
        .init(testDescription: "選項預覽", question: .init(question: "Q", options: [.init(label: "甲", preview: hidden)], multiSelect: false), hidden: true),
    ]

    @Test("提問卡的題目與選項也檢查", arguments: questions)
    func questionText(_ row: QuestionCase) {
        #expect(ApprovalText.hasInvisibleCharacters(.init(questions: [row.question])) == row.hidden)
    }
}
