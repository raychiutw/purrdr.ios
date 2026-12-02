import Foundation

/// 提示裡的一個選項(行為規格 §5.2、§5.4)。
public struct PromptOption: Sendable, Equatable, Hashable, Identifiable {
    /// 畫面上的編號;資料夾信任這類沒有編號的提示為 `nil`。
    public var number: Int?
    public var label: String
    /// 多選列的勾選狀態;不是勾選列為 `nil`。
    public var checked: Bool?
    /// 選項自己的按鍵(資料夾信任：方向鍵 × n 再 `enter`)。有值時照送。
    public var keys: [String]?
    /// 終端機游標目前停在這一列(agent 的預設選項)。
    public var isCursor: Bool

    public init(number: Int?, label: String, checked: Bool? = nil, keys: [String]? = nil, isCursor: Bool = false) {
        self.number = number
        self.label = label
        self.checked = checked
        self.keys = keys
        self.isCursor = isCursor
    }

    /// 在同一個提示內唯一。
    public var id: String { number.map { "\($0)" } ?? "label:\(label)" }
}

/// 使用者對提示的一個回答。
public enum PromptAnswer: Sendable, Equatable, Hashable {
    case option(PromptOption)
    /// 關閉 Codex 的 `@` 檔案選擇器。
    case closePicker
    /// 沒解析到選項時的通用鈕。
    case generic(GenericAnswer)
}

/// 回答時依序送給 pane 的一段輸入。
public enum AnswerInput: Sendable, Equatable {
    /// `pane.send_keys`。
    case keys([String])
    /// `pane.send_text`(原樣打字，不含 Enter)。
    case text(String)
}

extension BlockedPrompt {
    /// AskUserQuestion 最後的「Chat about this」(不回答、直接聊);沒有為 `nil`。
    public var chatOption: PromptOption? {
        guard kind == .menu else { return nil }
        return options.last { $0.isChatAboutThis && $0.number != nil }
    }

    /// 提問形狀的提示(勾選列、「Type something.」、「Chat about this」):手機改由提問卡回答(#807),
    /// 畫面上的這類選單只告知到終端機回答,不送任何按鍵。
    public var isQuestionShaped: Bool {
        kind == .menu && (isMultiSelect || chatOption != nil || options.contains { $0.isTypeSomething })
    }
}

extension PromptOption {
    public static let chatAboutThisLabel = "Chat about this"
    public static let typeSomethingLabel = "Type something."

    public var isChatAboutThis: Bool { checked == nil && label == Self.chatAboutThisLabel }

    /// 提問選單的自訂回答列(畫面上的「Type something.」)。
    var isTypeSomething: Bool { checked == nil && keys == nil && label == Self.typeSomethingLabel }

    /// 提問選單才有的列(勾選、自訂回答、聊聊):不能用按鍵回答。
    var isQuestionRow: Bool { checked != nil || isTypeSomething || isChatAboutThis }
}

/// 沒解析到選項時的通用鈕(行為規格 F8)。
public enum GenericAnswer: String, Sendable, Equatable, Hashable, CaseIterable {
    case confirm
    case one
    case two
    case escape
}

/// 回答提示時送給 pane 的按鍵(herdr 鍵名，`pane.send_keys`;行為規格 §5.5)。
public enum AnswerKeys {
    /// `answer` 要送的按鍵;`nil` = 不能從手機回答(顯示但停用)。
    /// 輸入組沒有回答方言、或回答方言沒驗證過的 agent 一律 `nil`(不送可能選錯的按鍵;畫面改打字或開終端機,#440)。
    public static func keys(for answer: PromptAnswer, agentKind: String) -> [String]? {
        guard let dialect = AgentCatalog.profile(forHerdrName: agentKind).input.answers, dialect.isVerified else { return nil }
        switch answer {
        case .option(let option):
            if let keys = option.keys { return keys }
            // 提問選單的列(勾選、自訂回答、聊聊)改由提問卡回答(#807),不送按鍵。
            if option.isQuestionRow { return nil }
            // 只有 1–9 能用一個按鍵輸入:「10」會先選 1,接著的「0」(與 Enter)又送出一個雜訊 turn(R-Q04)。
            guard let number = option.number, (1...9).contains(number) else { return nil }
            let digit = String(number)
            if dialect.digitAnswer == .digitAlone { return [digit] }
            return [digit, "enter"]
        case .closePicker:
            return ["esc"]
        case .generic(.confirm):
            return ["enter"]
        case .generic(.one):
            return ["1", "enter"]
        case .generic(.two):
            return ["2", "enter"]
        case .generic(.escape):
            return ["esc"]
        }
    }

    /// `answer` 要依序送的輸入;`nil` = 不能從手機回答。
    public static func inputs(for answer: PromptAnswer, agentKind: String) -> [AnswerInput]? {
        keys(for: answer, agentKind: agentKind).map { [.keys($0)] }
    }
}
