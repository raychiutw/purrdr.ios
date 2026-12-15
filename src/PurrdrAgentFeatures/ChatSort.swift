import Foundation
import PurrdrCore

/// 聊天排序(#1225、ADR-0032、GLOSSARY「聊天排序」):Agent 列表(已釘選組以外)的排列方式。
/// 存在這支裝置(`ChatSortStore`),不同步,不屬於「目前主機」。
public enum ChatSortOrder: String, CaseIterable, Identifiable, Sendable {
    /// 預設:需要你 → 進行中 → 完成與閒置,同狀態內最近活動在前。是順序、不是分段。
    case needsYouFirst
    /// 最近活動:工作中最前,其次最後訊息時間新到舊,沒有時間的最後。
    case recent
    /// 依主機名稱排列(不畫主機段落標題);同主機內維持原本順序。
    case host
    /// 依 Tab 名稱排列。
    case name

    public var id: String { rawValue }
    public static let `default`: ChatSortOrder = .needsYouFirst

    /// 存放用的字串。
    public var storedValue: String { rawValue }
    public init?(storedValue: String) { self.init(rawValue: storedValue) }
}

/// 狀態順序規則的單一來源(#1225):需要你 → 進行中 → 完成(含閒置、未知)。
/// 聊天列表的「需要你優先」排序與即時動態(#1227)共用,不要在別處另寫一份。
public enum ChatStatusOrder {
    /// 越小越前面:需要你 0、進行中 1、完成與閒置 2。
    public static func tier(of status: AgentStatus) -> Int {
        switch status {
        case .blocked: 0
        case .working: 1
        case .done, .idle, .unknown: 2
        }
    }

    /// 只有終端機的 Tab:指令跑著算進行中,其餘與閒置同級。
    public static func tier(of shell: ShellActivity?) -> Int {
        shell == .working ? 1 : 2
    }

    /// 一個 Tab 的狀態級別(頭像上的狀態;終端機看 shell 活動)。
    public static func tier(of tab: SpacesTab) -> Int {
        switch tab.avatar {
        case .agent(_, let status): tier(of: status)
        case .terminal: tier(of: tab.shellActivity)
        }
    }

    /// 「需要你優先」的單一比較器(聊天列表與即時動態 #1227 共用):狀態級別小的在前,同級內最近活動在前。
    /// 回傳 `lhs` 是否應排在 `rhs` 前面;級別與時間都相同時為 `nil`(由呼叫端維持原順序)。輸入只要級別與時間,不綁 Tab。
    public static func isOrderedBefore(
        _ lhs: (tier: Int, time: AgentRow.Time?), _ rhs: (tier: Int, time: AgentRow.Time?)
    ) -> Bool? {
        if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
        return isMoreRecent(lhs.time, than: rhs.time)
    }

    /// 最近活動:`now`(工作中)最前,其次日期新到舊,沒有時間的最後。回傳 `lhs` 是否應排在 `rhs` 前面;兩者相等時為 `nil`。
    public static func isMoreRecent(_ lhs: AgentRow.Time?, than rhs: AgentRow.Time?) -> Bool? {
        func key(_ time: AgentRow.Time?) -> Date {
            switch time {
            case .now: .distantFuture
            case .date(let date): date
            case nil: .distantPast
            }
        }
        let left = key(lhs), right = key(rhs)
        return left == right ? nil : left > right
    }
}

/// 聊天排序的純函式:輸入列(依原本的主機、Workspace、Tab 順序)與排序,輸出順序。相等的維持原本順序(穩定)。
public enum ChatSort {
    public static func ordered(_ tabs: [SpacesTab], by order: ChatSortOrder) -> [SpacesTab] {
        tabs.enumerated().sorted { lhs, rhs in
            let (a, b) = (lhs.element, rhs.element)
            switch order {
            case .needsYouFirst:
                if let before = ChatStatusOrder.isOrderedBefore(
                    (ChatStatusOrder.tier(of: a), a.agent?.time), (ChatStatusOrder.tier(of: b), b.agent?.time)) { return before }
            case .recent:
                if let recent = ChatStatusOrder.isMoreRecent(a.agent?.time, than: b.agent?.time) { return recent }
            case .host:
                let result = compare(a.location?.hostName, b.location?.hostName)
                if result != .orderedSame { return result == .orderedAscending }
            case .name:
                let result = compare(a.tabName ?? a.contentTitle, b.tabName ?? b.contentTitle)
                if result != .orderedSame { return result == .orderedAscending }
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private static func compare(_ lhs: String?, _ rhs: String?) -> ComparisonResult {
        (lhs ?? "").compare(rhs ?? "", options: [.caseInsensitive, .diacriticInsensitive, .numeric], locale: .current)
    }
}

extension ChatSortOrder {
    /// 選單上的名稱。
    public var title: LocalizedStringResource {
        switch self {
        case .needsYouFirst: "Needs You First"
        case .recent: "Recent Activity"
        case .host: "Host"
        case .name: "Name"
        }
    }
}

/// 聊天排序的本機存放處。
@MainActor
public protocol ChatSortStore: AnyObject {
    func load() -> ChatSortOrder
    func save(_ order: ChatSortOrder)
}

/// 只在記憶體:測試與 UI 測試用。
@MainActor
public final class InMemoryChatSortStore: ChatSortStore {
    private var order: ChatSortOrder

    public init(_ order: ChatSortOrder = .default) { self.order = order }

    public func load() -> ChatSortOrder { order }
    public func save(_ order: ChatSortOrder) { self.order = order }
}

/// 存在 `UserDefaults`(只在這支裝置);讀不懂的值退回預設。
@MainActor
public final class UserDefaultsChatSortStore: ChatSortStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "chatSort") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> ChatSortOrder {
        defaults.string(forKey: key).flatMap(ChatSortOrder.init(storedValue:)) ?? .default
    }

    public func save(_ order: ChatSortOrder) { defaults.set(order.storedValue, forKey: key) }
}
