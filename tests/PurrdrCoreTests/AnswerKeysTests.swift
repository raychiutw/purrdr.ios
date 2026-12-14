import PurrdrCore
import PurrdrTestSupport
import Testing

/// 回答「需要你」時送出的按鍵(行為規格 §5.5、R-Q03、R-Q04、R-Q07、R-Q08)。
///
/// 多一個 Enter 會回答下一題或在多選中多勾一列;Codex 的數字只移動游標，少了 Enter 就沒回答。
@Suite("回答的按鍵")
struct AnswerKeysTests {
    static func option(_ number: Int?, keys: [String]? = nil, checked: Bool? = nil) -> PromptOption {
        PromptOption(number: number, label: "Option", checked: checked, keys: keys)
    }

    @Test("Claude、Antigravity 的編號選項只送數字(多一個 Enter 會回答下一題)", arguments: ["claude", "agy", "antigravity", "antigravity-cli"])
    func digitOnlyAgents(kind: String) {
        #expect(AnswerKeys.keys(for: .option(Self.option(2)), agentKind: kind) == ["2"])
    }

    @Test("Codex:數字再 Enter(數字只移動游標)", arguments: ["codex"])
    func digitThenEnterAgents(kind: String) {
        #expect(AnswerKeys.keys(for: .option(Self.option(3)), agentKind: kind) == ["3", "enter"])
    }

    /// #440:回答按鍵沒驗證過就不送(送錯鍵可能誤放行危險操作);畫面改讓使用者打字或到終端機操作。
    @Test("沒有專屬支援的 agent(含 Grok、Pi、OMP)與只有顯示資訊的 agent 不送任何回答按鍵", arguments: ["grok", "grok-build", "pi", "omp", "opencode", "copilot", "somebody-new", ""])
    func unverifiedAgentsSendNothing(kind: String) {
        let option = Self.option(2)
        #expect(AnswerKeys.keys(for: .option(option), agentKind: kind) == nil)
        #expect(AnswerKeys.keys(for: .option(Self.option(nil, keys: ["down", "enter"])), agentKind: kind) == nil)
        #expect(AnswerKeys.keys(for: .closePicker, agentKind: kind) == nil)
        #expect(AnswerKeys.keys(for: .generic(.confirm), agentKind: kind) == nil)
        #expect(AnswerKeys.keys(for: .generic(.escape), agentKind: kind) == nil)
        #expect(AnswerKeys.inputs(for: .option(option), agentKind: kind) == nil)
    }

    @Test("編號 1–9 以外不能從手機回答(「10」會先選 1,再送出雜訊)", arguments: [10, 11, 0])
    func outOfRangeNumbersAreDisabled(number: Int) {
        #expect(AnswerKeys.keys(for: .option(Self.option(number)), agentKind: "claude") == nil)
        #expect(AnswerKeys.keys(for: .option(Self.option(number)), agentKind: "codex") == nil)
    }

    @Test("編號 1 與 9 是可回答的邊界")
    func boundaryNumbersAreAnswerable() {
        #expect(AnswerKeys.keys(for: .option(Self.option(1)), agentKind: "claude") == ["1"])
        #expect(AnswerKeys.keys(for: .option(Self.option(9)), agentKind: "claude") == ["9"])
    }

    @Test("勾選列不送任何按鍵(提問改由提問卡回答,#807),即使是 Claude 或 Codex")
    func checkboxRowsSendNothing() {
        #expect(AnswerKeys.keys(for: .option(Self.option(2, checked: false)), agentKind: "codex") == nil)
        #expect(AnswerKeys.keys(for: .option(Self.option(2, checked: true)), agentKind: "claude") == nil)
    }

    @Test("選項帶自己的按鍵(資料夾信任)時照送，不加數字")
    func ownKeysWin() {
        let trust = Self.option(nil, keys: ["down", "enter"])
        #expect(AnswerKeys.keys(for: .option(trust), agentKind: "claude") == ["down", "enter"])
        #expect(AnswerKeys.keys(for: .option(trust), agentKind: "codex") == ["down", "enter"])
    }

    @Test("沒有編號也沒有自己的按鍵的選項不能回答")
    func unnumberedWithoutKeysIsDisabled() {
        #expect(AnswerKeys.keys(for: .option(Self.option(nil)), agentKind: "claude") == nil)
    }

    @Test("關閉選擇器送 esc;通用鈕")
    func otherAnswers() {
        #expect(AnswerKeys.keys(for: .closePicker, agentKind: "codex") == ["esc"])
        #expect(AnswerKeys.keys(for: .generic(.confirm), agentKind: "claude") == ["enter"])
        #expect(AnswerKeys.keys(for: .generic(.one), agentKind: "claude") == ["1", "enter"])
        #expect(AnswerKeys.keys(for: .generic(.two), agentKind: "claude") == ["2", "enter"])
        #expect(AnswerKeys.keys(for: .generic(.escape), agentKind: "claude") == ["esc"])
    }

    // MARK: - 提問形狀的選單(#807):改由提問卡回答,不送按鍵

    static func screen(_ name: String) -> BlockedPrompt? {
        BlockedPromptParser.parse(screen: PaneScreens.text(name), agentKind: "claude")
    }

    @Test("「Type something.」與「Chat about this」列不送按鍵;同一張選單的普通選項也算提問形狀")
    func questionRowsSendNothing() throws {
        let prompt = try #require(Self.screen("claude-ask-question"))
        #expect(AnswerKeys.keys(for: .option(prompt.options[3]), agentKind: "claude") == nil)
        let single = try #require(Self.screen("claude-ask-single"))
        #expect(AnswerKeys.keys(for: .option(try #require(single.chatOption)), agentKind: "claude") == nil)
    }

    @Test("只有「Chat about this」的選單也算提問形狀(沒有勾選列與 Type something 時)")
    func chatOptionAloneIsQuestionShaped() {
        let chat = PromptOption(number: 2, label: PromptOption.chatAboutThisLabel)
        let prompt = BlockedPrompt(kind: .menu, question: "Q", options: [PromptOption(number: 1, label: "Blue"), chat])

        #expect(prompt.isQuestionShaped)
        #expect(AnswerKeys.keys(for: .option(chat), agentKind: "claude") == nil)
        #expect(AnswerKeys.keys(for: .option(prompt.options[0]), agentKind: "claude") == ["1"])
    }

    @Test("提問形狀:ask-question、ask-single、多選是;權限、檢閱畫面不是", arguments: [
        ("claude-ask-question", true), ("claude-ask-single", true), ("claude-ask-multiselect", true),
        ("claude-bash", false), ("claude-ask-review", false),
    ])
    func questionShapedDetection(screen: String, expected: Bool) throws {
        let prompt = try #require(Self.screen(screen))
        #expect(prompt.isQuestionShaped == expected)
    }

    @Test("一般回答的輸入就是它的按鍵")
    func plainAnswerInputsAreKeys() {
        #expect(AnswerKeys.inputs(for: .option(Self.option(2)), agentKind: "claude") == [.keys(["2"])])
        #expect(AnswerKeys.inputs(for: .option(Self.option(10)), agentKind: "claude") == nil)
    }
}
