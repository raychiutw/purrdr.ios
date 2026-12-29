import Foundation

/// 每個聊天在本機的偏好：釘選時間、靜音與最後開啟時間(#37「釘選、靜音…存本機」、#41 未讀)。
///
/// 以 Agent 的 session id 為 key(聊天綁定 session,herdr 回收 pane 編號時不會套到別人的聊天上)。
/// 沒有 session 的 Agent 不提供釘選與靜音(行為規格 F2.7)。
public struct ChatPreferences: Codable, Equatable, Sendable {
    /// session id → 釘選時間。「已釘選」群組依釘選時間排序(#41)。
    public var pinned: [String: Date]
    public var muted: Set<String>
    /// session id → 最後開啟(進入或離開對話)的時間。未讀是由它與預覽推導出來的，不另存旗標(行為規格 F2.6)。
    /// 以 session 為鍵:herdr 回收 pane 給新 session 時，新 session 沒有紀錄，自然重新算未讀。
    public var opened: [String: Date]
    /// 使用者自己標成未讀的 session(#1721);打開聊天就移除。和「未讀」(`opened` 推導)分開存,只在這支裝置。
    public var markedUnread: Set<String>

    public init(pinned: [String: Date] = [:], muted: Set<String> = [], opened: [String: Date] = [:], markedUnread: Set<String> = []) {
        self.markedUnread = markedUnread
        self.pinned = pinned
        self.muted = muted
        self.opened = opened
    }

    /// `opened` 的保留天數:超過這個天數、而且已不在主機快照裡的 session 才修剪(快照裡還在的聊天一律保留，未讀才準)。
    public static let openedRetentionDays = 30

    /// 修剪 `opened`:不在 `liveSessions` 且早於 `now` 往前 `openedRetentionDays` 天的紀錄移除。
    public mutating func pruneOpened(liveSessions: Set<String>, now: Date, calendar: Calendar = .current) {
        guard let cutoff = calendar.date(byAdding: .day, value: -Self.openedRetentionDays, to: now) else { return }
        opened = opened.filter { liveSessions.contains($0.key) || $0.value >= cutoff }
    }

    private enum CodingKeys: String, CodingKey { case pinned, muted, opened, markedUnread }

    /// #41 之前存的偏好沒有 `opened`:照樣讀出釘選與靜音。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pinned = try container.decode([String: Date].self, forKey: .pinned)
        muted = try container.decode(Set<String>.self, forKey: .muted)
        opened = try container.decodeIfPresent([String: Date].self, forKey: .opened) ?? [:]
        markedUnread = try container.decodeIfPresent(Set<String>.self, forKey: .markedUnread) ?? []
    }
}

/// 聊天偏好的本機存放處。
@MainActor
public protocol ChatPreferencesStore: AnyObject {
    func load() -> ChatPreferences
    func save(_ preferences: ChatPreferences)
}

/// 只在記憶體裡的存放處：測試與 UI 測試用(每次啟動都從空白開始)。
@MainActor
public final class InMemoryChatPreferencesStore: ChatPreferencesStore {
    private var preferences: ChatPreferences

    public init(_ preferences: ChatPreferences = ChatPreferences()) {
        self.preferences = preferences
    }

    public func load() -> ChatPreferences { preferences }
    public func save(_ preferences: ChatPreferences) { self.preferences = preferences }
}

/// 存在 `UserDefaults` 的存放處(只在這支裝置，不同步)。
@MainActor
public final class UserDefaultsChatPreferencesStore: ChatPreferencesStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "chatPreferences") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> ChatPreferences {
        guard let data = defaults.data(forKey: key),
              let preferences = try? JSONDecoder().decode(ChatPreferences.self, from: data) else { return ChatPreferences() }
        return preferences
    }

    public func save(_ preferences: ChatPreferences) {
        defaults.set(try? JSONEncoder().encode(preferences), forKey: key)
    }
}
