import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 聊天畫面出現哪些入口:能力 × 唯讀裝置 × 主機支援(#1602)。來源用虛構名稱:只看能力,不認名稱。
@Suite("聊天入口:依能力出現")
struct ConversationFeaturesTests {
    struct Case: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var origin: ConversationOrigin?
        var readOnly = false
        var hasSession = true
        var attachable = true
        var expected: ConversationFeatures
    }

    static func entries(
        herdrPane: Bool = false, composer: Bool = false, stop: Bool = false, terminal: Bool = false, attachments: Bool = false,
        skills: Bool = false, shellMode: Bool = false, usage: Bool = false, modelAndPermission: Bool = false, forceQuit: Bool = false,
        sendWhenDone: Bool = false, gitChanges: Bool = false, answer: Bool = false, answerAtSource: Bool = false, postsToGroup: Bool = false
    ) -> ConversationFeatures {
        var features = ConversationFeatures(
            herdrPane: herdrPane, composer: composer, stop: stop, terminal: terminal, attachments: attachments, skills: skills, shellMode: shellMode,
            usage: usage, modelAndPermission: modelAndPermission, forceQuit: forceQuit, sendWhenDone: sendWhenDone,
            gitChanges: gitChanges, answer: answer, answerAtSource: answerAtSource)
        features.postsToGroup = postsToGroup
        return features
    }

    /// herdr 的對話(沒有能力清單):與原本相同。
    static let herdr: [Case] = [
        Case(testDescription: "herdr", origin: .herdr, expected: entries(
            herdrPane: true, composer: true, stop: true, terminal: true, attachments: true, skills: true, shellMode: true, usage: true,
            modelAndPermission: true, forceQuit: true, sendWhenDone: true, gitChanges: true, answer: true)),
        Case(testDescription: "herdr 唯讀", origin: .herdr, readOnly: true, expected: entries(
            herdrPane: true, terminal: true, attachments: true, skills: true, shellMode: true, usage: true, modelAndPermission: true,
            sendWhenDone: true, gitChanges: true)),
        Case(testDescription: "herdr,主機不能附檔", origin: .herdr, attachable: false, expected: entries(
            herdrPane: true, composer: true, stop: true, terminal: true, skills: true, shellMode: true, usage: true, modelAndPermission: true,
            forceQuit: true, sendWhenDone: true, gitChanges: true, answer: true)),
    ]

    static let sources: [Case] = [
        Case(testDescription: "還不知道從哪裡來:只有輸入列(可打草稿)", origin: nil, expected: entries(composer: true)),
        Case(testDescription: "還不知道、唯讀", origin: nil, readOnly: true, expected: entries()),
        Case(testDescription: "來源斷線(沒有能力)", origin: source([]), expected: entries(usage: true, answerAtSource: true)),
        Case(testDescription: "只能讀", origin: source([.read]), expected: entries(usage: true, answerAtSource: true)),
        Case(testDescription: "可送出", origin: source([.read, .send]), expected: entries(composer: true, skills: true, usage: true, modelAndPermission: true, sendWhenDone: true, answerAtSource: true)),
        Case(testDescription: "可在群組發言:有輸入列,沒有附件與 skill 選單", origin: source([.read, .postToGroup, .stop, .answer]),
             expected: entries(composer: true, stop: true, usage: true, sendWhenDone: true, answer: true, postsToGroup: true)),
        Case(testDescription: "同時能送出與在群組發言:文字會貼到群組,沒有 skill 選單", origin: source([.send, .postToGroup]),
             expected: entries(composer: true, usage: true, sendWhenDone: true, answerAtSource: true, postsToGroup: true)),
        Case(testDescription: "可在群組發言、唯讀:沒有輸入列", origin: source([.read, .postToGroup]), readOnly: true,
             expected: entries(usage: true, sendWhenDone: true, answerAtSource: true)),
        Case(testDescription: "可停止:沒有強制結束", origin: source([.read, .stop]), expected: entries(stop: true, usage: true, answerAtSource: true)),
        Case(testDescription: "有終端機", origin: source([.read, .terminal]), expected: entries(terminal: true, usage: true, answerAtSource: true)),
        Case(testDescription: "唯讀裝置沒有輸入列與停止", origin: source([.read, .send, .stop, .terminal]), readOnly: true,
             expected: entries(terminal: true, skills: true, usage: true, modelAndPermission: true, sendWhenDone: true, answerAtSource: true)),
        Case(testDescription: "全部能力仍沒有附件、shell 模式、Git",
             origin: source([.read, .send, .answer, .stop, .terminal]),
             expected: entries(composer: true, stop: true, terminal: true, skills: true, usage: true, modelAndPermission: true, sendWhenDone: true, answer: true)),
        Case(testDescription: "可回答、唯讀:不能答,也不叫人去別處", origin: source([.read, .answer]), readOnly: true, expected: entries(usage: true)),
        Case(testDescription: "可送出但沒有 session:不能排「做完再送」", origin: source([.read, .send]), hasSession: false,
             expected: entries(composer: true, skills: true, usage: true, modelAndPermission: true, answerAtSource: true)),
    ]

    static func source(_ capabilities: Set<ConversationCapability>) -> ConversationOrigin {
        .source(ConversationSource(id: "nimbus", name: "Nimbus", capabilities: capabilities))
    }

    @Test("入口組合", arguments: herdr + sources)
    func table(_ row: Case) {
        let features = ConversationFeatures(
            origin: row.origin, isReadOnly: row.readOnly, supportsAttachments: row.attachable, hasSession: row.hasSession)

        var expected = row.expected
        (expected.chat, expected.opensInTerminal, expected.isFromConversationSource) = (features.chat, features.opensInTerminal, features.isFromConversationSource)
        #expect(features == expected)
    }

    struct Screens: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var origin: ConversationOrigin?
        var chat: Bool
        var opensInTerminal = false
        var isSource = false
    }

    @Test("打開時的畫面與終端機尺寸策略(#1607)", arguments: [
        Screens(testDescription: "herdr", origin: .herdr, chat: true),
        Screens(testDescription: "還不知道", origin: nil, chat: true),
        Screens(testDescription: "能讀、有終端機:開聊天", origin: source([.read, .terminal]), chat: true, isSource: true),
        Screens(testDescription: "不能讀:直接終端機,沒有聊天可切", origin: source([.send, .stop, .terminal]), chat: false,
                opensInTerminal: true, isSource: true),
        Screens(testDescription: "不能讀但能回答:仍開終端機,保留聊天看核准", origin: source([.answer, .terminal]), chat: true,
                opensInTerminal: true, isSource: true),
        Screens(testDescription: "沒有終端機", origin: source([.read]), chat: true, isSource: true),
        Screens(testDescription: "來源斷線", origin: source([]), chat: true, isSource: true),
    ])
    func screens(_ row: Screens) {
        let features = ConversationFeatures(origin: row.origin)

        #expect(features.chat == row.chat)
        #expect(features.opensInTerminal == row.opensInTerminal)
        #expect(features.isFromConversationSource == row.isSource)
    }

    @Test("沒有 Git 變更的對話,「⋯」沒有那一項")
    func gitEntry() {
        var input = ConversationMoreMenuPlan.Input()
        input.hasGitChanges = false

        #expect(!ConversationMoreMenuPlan(input).groups.joined().contains { $0.item == .gitChanges })
    }
}
