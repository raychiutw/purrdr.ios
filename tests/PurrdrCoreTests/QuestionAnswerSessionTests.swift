import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 提問卡的作答狀態(#807):步驟、單選多選規則、自行輸入、檢閱頁、送出內容。
@Suite("提問作答狀態", .timeLimit(.minutes(1)))
struct QuestionAnswerSessionTests {
    private static func question(_ text: String, options: [String] = ["甲", "乙", "丙"], multi: Bool = false) -> HostServiceProtocol.Question {
        .init(question: text, options: options.map { .init(label: $0) }, multiSelect: multi)
    }

    private static func session(_ questions: [HostServiceProtocol.Question]) -> QuestionAnswerSession {
        QuestionAnswerSession(content: .init(questions: questions))
    }

    @Test("單題單選:沒有檢閱頁,點了就送出")
    func singleQuestionSingleSelectSubmitsOnTap() {
        var session = Self.session([Self.question("Q1")])

        let advance = session.tapOption(1)

        #expect(advance == .submit)
        #expect(!session.hasReview)
        #expect(session.stepCount == 1)
        #expect(session.answerItems() == [.init(selected: ["乙"])])
    }

    @Test("allow_other 為 false:不顯示自行輸入,輸入的文字也不算答案;省略或 true 照舊可自訂")
    func allowOtherFalseHidesCustomEntry() {
        let closed: HostServiceProtocol.Question = .init(
            question: "Q1", options: [.init(label: "甲")], multiSelect: false, allowOther: false)
        let open: HostServiceProtocol.Question = .init(
            question: "Q2", options: [.init(label: "甲")], multiSelect: false, allowOther: true)
        var session = Self.session([closed, open, Self.question("Q3")])

        #expect(!session.allowsCustomText(of: 0))
        #expect(session.allowsCustomText(of: 1))
        #expect(session.allowsCustomText(of: 2))

        session.setCustomText("自己的答案", of: 0)
        #expect(session.customText(of: 0).isEmpty)
        #expect(!session.isAnswered(0))
        #expect(session.answerItems()[0] == .init(selected: nil, text: nil))

        session.setCustomText("可以", of: 1)
        #expect(session.isAnswered(1))
    }

    @Test("allow_other 解碼:false、true 與省略")
    func allowOtherDecoding() throws {
        func decode(_ extra: String) throws -> HostServiceProtocol.Question {
            let json = "{\"question\":\"Q\",\"options\":[],\"multi_select\":false\(extra)}"
            return try JSONDecoder().decode(HostServiceProtocol.Question.self, from: Data(json.utf8))
        }
        #expect(try decode(",\"allow_other\":false").allowOther == false)
        #expect(try decode(",\"allow_other\":true").allowOther == true)
        #expect(try decode("").allowOther == nil)
    }

    @Test("單題單選打字:要按送出才送(打字後才出現送出鈕)")
    func singleQuestionCustomTextNeedsSendButton() {
        var session = Self.session([Self.question("Q1")])
        #expect(!session.showsSendButton)

        session.setCustomText("  自己的答案 ", of: 0)

        #expect(session.showsSendButton)
        #expect(session.canSendAnswer)
        #expect(session.answerItems() == [.init(selected: nil, text: "自己的答案")])
    }

    @Test("多題:單選點了自動前進,最後進檢閱頁,可回去改")
    func multiQuestionSingleSelectAdvancesToReview() {
        var session = Self.session([Self.question("Q1"), Self.question("Q2")])

        #expect(session.tapOption(0) == .next)
        #expect(session.step == 1)
        #expect(session.tapOption(2) == .next)
        #expect(session.isReview)
        #expect(session.stepCount == 3)

        session.jump(to: 0)
        #expect(session.tapOption(1) == .next)
        #expect(session.answerItems() == [.init(selected: ["乙"]), .init(selected: ["丙"])])
    }

    @Test("多選:只切換勾選、不前進、不鎖住其他選項;有多選就有檢閱頁")
    func multiSelectTogglesWithoutAdvancing() {
        var session = Self.session([Self.question("Q1", multi: true)])

        #expect(session.hasReview)
        #expect(session.tapOption(0) == .stay)
        #expect(session.tapOption(2) == .stay)
        #expect(session.step == 0)
        #expect(session.isSelected(option: 0, in: 0) && session.isSelected(option: 2, in: 0))
        #expect(session.tapOption(0) == .stay)
        #expect(!session.isSelected(option: 0, in: 0))
        #expect(session.answerItems() == [.init(selected: ["丙"])])
    }

    @Test("多選:按繼續才前進,沒勾也沒寫不能繼續")
    func multiSelectContinueNeedsAnAnswer() {
        var session = Self.session([Self.question("Q1", multi: true), Self.question("Q2")])
        #expect(!session.canContinue)

        session.tapOption(1)
        #expect(session.canContinue)
        session.next()

        #expect(session.step == 1)
    }

    @Test("多選:自行輸入與勾選並存")
    func multiSelectCustomTextCoexists() {
        var session = Self.session([Self.question("Q1", multi: true)])

        session.tapOption(0)
        session.setCustomText("另外這個", of: 0)

        #expect(session.isSelected(option: 0, in: 0))
        #expect(session.answerItems() == [.init(selected: ["甲"], text: "另外這個")])
        #expect(session.answerParts(of: 0) == ["甲", "另外這個"])
    }

    @Test("單選:打字取代已選,文字留著;再點選項取代文字但文字還在框裡")
    func singleSelectCustomTextReplacesButKeepsText() {
        var session = Self.session([Self.question("Q1"), Self.question("Q2")])
        session.tapOption(1)
        session.jump(to: 0)

        session.setCustomText("我想要別的", of: 0)
        #expect(!session.isSelected(option: 1, in: 0))
        #expect(session.answerItems().first == .init(selected: nil, text: "我想要別的"))

        session.tapOption(2)
        #expect(session.customText(of: 0) == "我想要別的")
        #expect(session.answerItems().first == .init(selected: ["丙"]))
    }

    @Test("只有空白的自行輸入不算答案")
    func blankCustomTextIsNotAnAnswer() {
        var session = Self.session([Self.question("Q1", multi: true)])

        session.setCustomText("   \n ", of: 0)

        #expect(!session.isAnswered(0))
        #expect(!session.canSendAnswer)
    }

    @Test("沒答完:列出未答題號,不能送整組答案")
    func unansweredBlocksSend() {
        var session = Self.session([Self.question("Q1"), Self.question("Q2"), Self.question("Q3")])
        session.tapOption(0)
        session.jump(to: 2)
        session.tapOption(1)

        #expect(session.unansweredNumbers == [2])
        #expect(!session.canSendAnswer)

        session.jump(to: 1)
        session.tapOption(0)
        #expect(session.unansweredNumbers.isEmpty)
        #expect(session.canSendAnswer)
    }

    @Test("頁籤:可跳題;跳不出範圍;back 到第一題停住")
    func jumpAndBackAreClamped() {
        var session = Self.session([Self.question("Q1"), Self.question("Q2")])

        session.jump(to: 9)
        #expect(session.step == 0)
        session.jump(to: 2)
        #expect(session.isReview)
        session.back()
        #expect(session.step == 1)
        session.back()
        session.back()
        #expect(session.step == 0)
    }

    @Test("先討論只帶已選的答案(沒選的題不帶)")
    func discussItemsOnlyIncludeSelections() {
        var session = Self.session([Self.question("Q1"), Self.question("Q2", multi: true)])
        session.tapOption(0)
        session.tapOption(1)
        session.tapOption(2)

        #expect(session.discussItems() == [.init(selected: ["甲"]), .init(selected: ["乙", "丙"])])
        #expect(Self.session([Self.question("Q1")]).discussItems().isEmpty)
    }

    @Test("多選的答案依選項順序,不依點選順序")
    func multiSelectAnswersFollowOptionOrder() {
        var session = Self.session([Self.question("Q1", multi: true)])
        session.tapOption(2)
        session.tapOption(0)

        #expect(session.answerItems() == [.init(selected: ["甲", "丙"])])
    }

    @Test("草稿可以編碼再還原;形狀對不上就不相容")
    func draftRoundTripsAndChecksShape() throws {
        let content = HostServiceProtocol.QuestionContent(questions: [Self.question("Q1", multi: true), Self.question("Q2")])
        var session = QuestionAnswerSession(content: content)
        session.tapOption(1)
        session.setCustomText("備註", of: 0)
        session.next()

        let restored = try JSONDecoder().decode(QuestionAnswerSession.self, from: JSONEncoder().encode(session))

        #expect(restored == session)
        #expect(restored.step == 1)
        #expect(restored.isCompatible(with: content))
        #expect(!restored.isCompatible(with: .init(questions: [Self.question("Q1")])))
        #expect(!restored.isCompatible(with: .init(questions: [Self.question("Q1", options: ["甲"], multi: true), Self.question("Q2")])))
    }
}
