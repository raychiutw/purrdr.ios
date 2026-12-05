import Foundation

/// 推播通知的副標題(主機名稱)補上規則(#431)。
///
/// 後台永遠不知道主機名稱:通知到達手機後,Notification Service Extension 依 payload 根層的 `pairing`
/// (配對密鑰雜湊)查 App Group 裡的對應表,把主機名稱填進副標題。
public enum PushNotificationEnrichment {
    /// 後台(ADR-0016、#706)記得這組配對的電腦名稱時,會自己把名稱放進 `aps.alert.subtitle`:
    /// 副標題已有內容就**用後台的、不再補**(不重複顯示,也不被本機對應表蓋掉);沒帶(舊配對、後台沒有名稱)才由本機對應表補上。
    ///
    /// 補完的通知內容:標題由後台組好(`workspace · Tab` 或只有 workspace),這裡不動它。
    public struct Content: Equatable, Sendable {
        public var title: String
        public var subtitle: String

        public init(title: String, subtitle: String) {
            self.title = title
            self.subtitle = subtitle
        }
    }

    /// payload + 對應表 → 通知內容。查不到(沒有 `pairing`、對應表沒有那一組、名稱是空的)就原樣回傳。
    public static func enriched(
        title: String, subtitle: String, userInfo: [AnyHashable: Any], hostNames: [String: String]
    ) -> Content {
        guard subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let pairing = userInfo["pairing"] as? String, let name = hostNames[pairing]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !name.isEmpty
        else { return Content(title: title, subtitle: subtitle) }
        return Content(title: title, subtitle: name)
    }

    /// 「通知帶內容」(#961、purrdr.server#70):配對開著旗標時,後台把 Agent 最後一則回覆的開頭放在 `aps.alert.body`,
    /// `loc-key` 留作備援。系統同時有兩者時顯示哪個以實機為準(#961 的阻擋項);Extension 在這裡取出預覽,
    /// 有就把內文換成它(系統已經顯示 body 時是同一段文字,等於沒改)。沒有、空白或不是字串回 `nil`:維持 `loc-key` 的固定文字。
    /// 旗標與機密偵測都在更上游(主機與後台)決定,這裡只做純文字替換,不查任何本機紀錄。
    public static func previewBody(userInfo: [AnyHashable: Any]) -> String? {
        guard let aps = userInfo["aps"] as? [AnyHashable: Any], let alert = aps["alert"] as? [AnyHashable: Any],
              let body = alert["body"] as? String
        else { return nil }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// 「配對雜湊 → 主機顯示名稱」對應表(不含金鑰或權杖),app 寫、extension 讀。
public enum PushHostNameMap {
    /// 由配對(主機 id → 雜湊)與主機名稱(主機 id → 名稱)組出對應表;沒有名稱的配對略過。
    public static func make(pairings: [String: String], hostNames: [String: String]) -> [String: String] {
        var map: [String: String] = [:]
        for (host, keyHash) in pairings {
            if let name = hostNames[host] { map[keyHash] = name }
        }
        return map
    }
}

/// 共用儲存(正式是 App Group 的 `UserDefaults`)。
public protocol PushHostNameSharing: Sendable {
    func save(_ names: [String: String])
    func load() -> [String: String]
}

/// 存在 `UserDefaults` 套件(正式是 App Group)的對應表。
/// `@unchecked`:唯一的儲存屬性是 `let defaults`,`UserDefaults` 官方文件保證執行緒安全(只是型別沒標 Sendable);沒有其他可變狀態。
public struct UserDefaultsPushHostNames: PushHostNameSharing, @unchecked Sendable {
    public static let appGroupID = "group.com.raychiu.purrdr"
    static let key = "push.hostNames"
    private let defaults: UserDefaults?

    public init(suiteName: String = UserDefaultsPushHostNames.appGroupID) {
        defaults = UserDefaults(suiteName: suiteName)
    }

    public func save(_ names: [String: String]) {
        defaults?.set(names, forKey: Self.key)
    }

    public func load() -> [String: String] {
        defaults?.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }
}
