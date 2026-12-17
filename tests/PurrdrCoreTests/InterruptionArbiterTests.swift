import PurrdrCore
import Testing

/// 打斷仲裁(#1433、#1442):同一時間最多一個呈現、任務期間只進等待、排序、撤回、稍後與叫回。
@Suite("打斷仲裁")
struct InterruptionArbiterTests {
    enum Step {
        case submit(String, InterruptionPriority)
        case withdraw(String)
        case resolve(String)
        case postpone(String)
        case open(String)
        case recall(String)
        case begin(String)
        case end(String)
    }

    struct Case: CustomTestStringConvertible {
        let name: String
        let steps: [Step]
        let presented: String?
        let waiting: [String]
        var testDescription: String { name }
    }

    static func run(_ steps: [Step]) -> InterruptionArbiter<String> {
        var arbiter = InterruptionArbiter<String>()
        for step in steps {
            switch step {
            case .submit(let id, let kind): arbiter.submit(id, kind: kind)
            case .withdraw(let id): arbiter.withdraw(id)
            case .resolve(let id): arbiter.resolve(id)
            case .postpone(let id): arbiter.postpone(id)
            case .open(let id): arbiter.open(id)
            case .recall(let id): arbiter.recall { $0 == id }
            case .begin(let task): arbiter.beginTask(InterruptionTask(task))
            case .end(let task): arbiter.endTask(InterruptionTask(task))
            }
        }
        return arbiter
    }

    static let cases: [Case] = [
        Case(name: "沒有任務:送出就呈現",
             steps: [.submit("a", .notice)], presented: "a", waiting: []),
        Case(name: "同時最多一個呈現:後到的等待",
             steps: [.submit("a", .notice), .submit("b", .notice)], presented: "a", waiting: ["b"]),
        Case(name: "呈現中不被更重要的搶走",
             steps: [.submit("a", .notice), .submit("b", .expiringAnswer)], presented: "a", waiting: ["b"]),
        Case(name: "排序:會過期且要回答 > 要決定 > 告知;同級依送出先後",
             steps: [.begin("t"), .submit("n1", .notice), .submit("d1", .decision), .submit("x1", .expiringAnswer),
                     .submit("n2", .notice), .submit("x2", .expiringAnswer)],
             presented: nil, waiting: ["x1", "x2", "d1", "n1", "n2"]),
        Case(name: "再次送出同一個:不重排、不重複",
             steps: [.begin("t"), .submit("a", .notice), .submit("b", .notice), .submit("a", .notice)],
             presented: nil, waiting: ["a", "b"]),
        Case(name: "已處理:換排第一的",
             steps: [.submit("a", .notice), .submit("b", .notice), .submit("c", .decision), .resolve("a")],
             presented: "c", waiting: ["b"]),
        Case(name: "撤回呈現中的:換排第一的",
             steps: [.submit("a", .notice), .submit("b", .notice), .withdraw("a")], presented: "b", waiting: []),
        Case(name: "撤回等待中的:從等待移除",
             steps: [.submit("a", .notice), .submit("b", .notice), .withdraw("b")], presented: "a", waiting: []),
        Case(name: "撤回不存在的:沒有變化",
             steps: [.submit("a", .notice), .withdraw("z")], presented: "a", waiting: []),
        Case(name: "任務進行中:送出只進等待",
             steps: [.begin("t"), .submit("a", .expiringAnswer)], presented: nil, waiting: ["a"]),
        Case(name: "任務開始不收掉已呈現的",
             steps: [.submit("a", .notice), .begin("t"), .submit("b", .notice)], presented: "a", waiting: ["b"]),
        Case(name: "任務期間處理掉呈現中的:不自動呈現下一個",
             steps: [.submit("a", .notice), .submit("b", .notice), .begin("t"), .resolve("a")],
             presented: nil, waiting: ["b"]),
        Case(name: "任務結束:呈現排第一的",
             steps: [.begin("t"), .submit("a", .notice), .submit("b", .expiringAnswer), .end("t")],
             presented: "b", waiting: ["a"]),
        Case(name: "多個任務重疊:最後一個結束才呈現",
             steps: [.begin("t1"), .begin("t2"), .submit("a", .notice), .end("t1")], presented: nil, waiting: ["a"]),
        Case(name: "多個任務重疊:都結束後呈現",
             steps: [.begin("t1"), .begin("t2"), .submit("a", .notice), .end("t1"), .end("t2")],
             presented: "a", waiting: []),
        Case(name: "同一個任務開始兩次、結束一次:任務已結束",
             steps: [.begin("t"), .begin("t"), .submit("a", .notice), .end("t")], presented: "a", waiting: []),
        Case(name: "結束沒開始過的任務:沒有變化",
             steps: [.begin("t"), .submit("a", .notice), .end("z")], presented: nil, waiting: ["a"]),
        Case(name: "任務期間從等待中打開:呈現它,其他照排",
             steps: [.begin("t"), .submit("a", .expiringAnswer), .submit("b", .notice), .open("b")],
             presented: "b", waiting: ["a"]),
        Case(name: "從等待中打開時已有呈現的:原本那個回到等待",
             steps: [.submit("a", .notice), .submit("b", .notice), .open("b")], presented: "b", waiting: ["a"]),
        Case(name: "打開不在等待中的:沒有變化",
             steps: [.begin("t"), .submit("a", .notice), .open("z")], presented: nil, waiting: ["a"]),
        Case(name: "稍後:收起、不在等待,換下一個",
             steps: [.submit("a", .notice), .submit("b", .notice), .postpone("a")], presented: "b", waiting: []),
        Case(name: "稍後的再次送出:仍然稍後",
             steps: [.submit("a", .notice), .postpone("a"), .submit("a", .notice)], presented: nil, waiting: []),
        Case(name: "稍後的被撤回後再送出:仍然稍後(稍後記的是那一個)",
             steps: [.submit("a", .notice), .postpone("a"), .withdraw("a"), .submit("a", .notice)],
             presented: nil, waiting: []),
        Case(name: "叫回稍後的:重新呈現",
             steps: [.submit("a", .notice), .postpone("a"), .recall("a")], presented: "a", waiting: []),
        Case(name: "叫回只影響符合的,其他稍後的不動",
             steps: [.submit("a", .notice), .submit("b", .notice), .postpone("a"), .postpone("b"), .recall("b")],
             presented: "b", waiting: []),
        Case(name: "叫回後再稍後:又收起",
             steps: [.submit("a", .notice), .postpone("a"), .recall("a"), .postpone("a")], presented: nil, waiting: []),
        Case(name: "任務期間叫回:只進等待",
             steps: [.submit("a", .notice), .postpone("a"), .begin("t"), .recall("a")], presented: nil, waiting: ["a"]),
        Case(name: "稍後一個已不在的:之後送出的不受影響",
             steps: [.postpone("a"), .submit("b", .notice)], presented: "b", waiting: []),
    ]

    @Test("仲裁結果", arguments: cases)
    func outcome(_ testCase: Case) {
        let arbiter = Self.run(testCase.steps)
        #expect(arbiter.presented?.id == testCase.presented)
        #expect(arbiter.waiting.map(\.id) == testCase.waiting)
    }

    @Test("再次送出可以改種類:依新的種類排序")
    func resubmitChangesKind() {
        let arbiter = Self.run([.begin("t"), .submit("a", .notice), .submit("b", .decision), .submit("a", .expiringAnswer)])
        #expect(arbiter.waiting.map(\.id) == ["a", "b"])
        #expect(arbiter.waiting.first?.kind == .expiringAnswer)
    }

    @Test("有沒有任務進行中")
    func hasTask() {
        #expect(Self.run([]).hasTask == false)
        #expect(Self.run([.begin("t")]).hasTask == true)
        #expect(Self.run([.begin("t"), .end("t")]).hasTask == false)
    }
}
