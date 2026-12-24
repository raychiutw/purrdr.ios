import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 聊天畫面出現哪些入口:能力 × 唯讀裝置 × 主機支援(#1602)。來源用虛構名稱:只看能力,不認名稱。
@Suite("聊天入口:依能力出現")
struct ConversationFeaturesTests {
    struct Case: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var capabilities: Set<ConversationCapability>?
        var readOnly = false
        var attachable = true
        var expected: ConversationFeatures
    }

    static func entries(
        herdrPane: Bool = false, composer: Bool = false, stop: Bool = false, terminal: Bool = false, attachments: Bool = false,
        slash: Bool = false, usage: Bool = false, modelAndPermission: Bool = false
    ) -> ConversationFeatures {
        ConversationFeatures(
            herdrPane: herdrPane, composer: composer, stop: stop, terminal: terminal, attachments: attachments, slash: slash,
            usage: usage, modelAndPermission: modelAndPermission)
    }

    /// herdr 的對話(沒有能力清單):與原本相同。
    static let herdr: [Case] = [
        Case(testDescription: "herdr", capabilities: nil, expected: entries(
            herdrPane: true, composer: true, stop: true, terminal: true, attachments: true, slash: true, usage: true,
            modelAndPermission: true)),
        Case(testDescription: "herdr 唯讀", capabilities: nil, readOnly: true, expected: entries(
            herdrPane: true, terminal: true, attachments: true, slash: true, usage: true, modelAndPermission: true)),
        Case(testDescription: "herdr,主機不能附檔", capabilities: nil, attachable: false, expected: entries(
            herdrPane: true, composer: true, stop: true, terminal: true, slash: true, usage: true, modelAndPermission: true)),
    ]

    static let sources: [Case] = [
        Case(testDescription: "來源斷線(沒有能力)", capabilities: [], expected: entries()),
        Case(testDescription: "只能讀", capabilities: [.read], expected: entries()),
        Case(testDescription: "可送出", capabilities: [.read, .send], expected: entries(composer: true)),
        Case(testDescription: "可停止", capabilities: [.read, .stop], expected: entries(stop: true)),
        Case(testDescription: "有終端機", capabilities: [.read, .terminal], expected: entries(terminal: true)),
        Case(testDescription: "唯讀裝置沒有輸入列與停止", capabilities: [.read, .send, .stop, .terminal], readOnly: true,
             expected: entries(terminal: true)),
        Case(testDescription: "全部能力仍沒有附件、slash、用量、模型與權限模式", capabilities: [.read, .send, .answer, .stop, .terminal],
             expected: entries(composer: true, stop: true, terminal: true)),
    ]

    @Test("入口組合", arguments: herdr + sources)
    func table(_ row: Case) {
        let features = ConversationFeatures(
            source: row.capabilities.map { ConversationSource(name: "Nimbus", capabilities: $0) }, isReadOnly: row.readOnly,
            supportsAttachments: row.attachable)

        #expect(features == row.expected)
    }
}
