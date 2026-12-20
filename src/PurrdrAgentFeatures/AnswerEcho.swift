import Foundation
import PurrdrCore

/// 回答核准或提問成功後留在對話裡的「你選了什麼」(每個 Pane 一則,只在這支裝置本機、不上傳)。
/// 選項卡本身已收掉;這一則留在對話最底的「需要你」列,規則如下(都只看錨點之後的新內容,**錨點找不到就保留**):
/// - 使用者之後又送出訊息(新的一輪):收起。
/// - 提問與核准共用同一條保險網:錨點之後出現任何較新的 Agent 紀錄(新的列、錨點那串工具多了步驟或結果)就收起,
///   讓紀錄以更新的內容接手顯示;收起不依賴答案比對(紀錄的措辭、Agent 種類或主機版本都不影響)。
/// - 同一個 Pane 有下一則回音時被取代。
public struct AnswerEcho: Equatable, Sendable {
    /// 回答當下對話的位置;之後新增的內容才算新的。
    public struct Anchor: Equatable, Sendable {
        public enum Position: Equatable, Sendable {
            /// 回答時對話還是空的:之後的任何列都算新的。
            case start
            /// 回答時對話紀錄最後一列的 id(不含本機的送出回音)。
            case entry(String)
        }

        public var position: Position
        /// 最後一列若是工具串:當時的步驟數、已有結果的步驟數。
        /// (工具串的後續步驟與結果會原地更新同一列,所以要記基準才分得出哪些是回答之後才有的。)
        public var steps: Int
        public var filledResults: Int
        /// 回答當下還在等紀錄確認的送出回音:回答之前就送出的,不算回答之後的新一輪。
        public var pendingPromptIDs: Set<String>

        public init(position: Position, steps: Int = 0, filledResults: Int = 0, pendingPromptIDs: Set<String> = []) {
            self.position = position
            self.steps = steps
            self.filledResults = filledResults
            self.pendingPromptIDs = pendingPromptIDs
        }

        /// 對話目前的位置(回答成功的當下記下)。
        /// 錨點只綁對話紀錄的列:本機送出回音被確認時 id 會換成紀錄的使用者訊息,而且沒有時間的新紀錄會排在它前面,
        /// 綁在它上面不是找不到錨點(回音永遠保留),就是看不到之後的新紀錄。
        public static func current(in entries: [ConversationEntry]) -> Anchor {
            let pending = Set(entries.compactMap { entry -> String? in
                if case .echo = entry { entry.id } else { nil }
            })
            guard let last = entries.last(where: { if case .item = $0 { true } else { false } }) else {
                return Anchor(position: .start, pendingPromptIDs: pending)
            }
            guard case .item(.toolRun(let run)) = last else {
                return Anchor(position: .entry(last.id), pendingPromptIDs: pending)
            }
            return Anchor(
                position: .entry(last.id), steps: run.steps.count, filledResults: AnswerEcho.filledResultCount(run),
                pendingPromptIDs: pending)
        }
    }

    /// 回答之後對話裡的新內容(沒有錨點可比對時沒有這份證據,回音保留)。
    package struct Evidence: Equatable {
        var startsNewTurn: Bool
        var hasNewerRecord: Bool

        package init(startsNewTurn: Bool = false, hasNewerRecord: Bool = false) {
            self.startsNewTurn = startsNewTurn
            self.hasNewerRecord = hasNewerRecord
        }
    }

    public var prompt: AnsweredPrompt
    /// `nil`:聊天沒有回報位置,無法判斷,保留。
    public var anchor: Anchor?

    public init(prompt: AnsweredPrompt, anchor: Anchor?) {
        self.prompt = prompt
        self.anchor = anchor
    }

    /// 錨點之後對話新增的內容;錨點找不到(被修剪、換頁、快取還原、id 改變)是 `nil`,代表無法判斷。
    package func evidence(in entries: [ConversationEntry]) -> Evidence? {
        guard let anchor else { return nil }
        let fresh: ArraySlice<ConversationEntry>
        var anchorRun: ToolRun?
        switch anchor.position {
        case .start:
            fresh = entries[...]
        case .entry(let id):
            guard let index = entries.lastIndex(where: { $0.id == id }) else { return nil }
            fresh = entries[(index + 1)...]
            if case .item(.toolRun(let run)) = entries[index] { anchorRun = run }
        }
        var newer = false
        if let run = anchorRun {
            newer = run.steps.count > anchor.steps || Self.filledResultCount(run) > anchor.filledResults
        }
        var startsNewTurn = false
        for entry in fresh {
            switch entry {
            case .echo:
                if !anchor.pendingPromptIDs.contains(entry.id) { startsNewTurn = true }
            case .item(.user):
                startsNewTurn = true
            case .item(.toolRun):
                newer = true
            case .item:
                newer = true
            }
        }
        return Evidence(startsNewTurn: startsNewTurn, hasNewerRecord: newer)
    }

    /// 這些新內容讓回音可以收起了嗎。收起規則只在這裡,提問與核准共用:
    /// 新的一輪,或錨點之後出現任何較新的 Agent 紀錄(這一輪已繼續往下走)就收起,不依賴答案比對。
    package func isSettled(by evidence: Evidence) -> Bool {
        evidence.startsNewTurn || evidence.hasNewerRecord
    }

    static func filledResultCount(_ run: ToolRun) -> Int {
        run.steps.count { step in
            if case .call(let call) = step.kind { call.result != nil } else { false }
        }
    }
}
