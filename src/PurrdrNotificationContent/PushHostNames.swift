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
        title: String, subtitle: String, userInfo: [AnyHashable: Any], hostNames: [String: String],
        sourceNames: [String: [String: String]] = [:]
    ) -> Content {
        let name = (userInfo["pairing"] as? String).flatMap { hostNames[$0] }?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let source = sourceName(userInfo: userInfo, sourceNames: sourceNames) {
            return fromSource(source, title: title, subtitle: subtitle, userInfo: userInfo, hostName: name)
        }
        // 新欄位版面(#1229):副標題「主機 · Workspace」,主機縮成 8 字。
        if let unified = PushChatFields.subtitle(current: subtitle, userInfo: userInfo) {
            return Content(title: title, subtitle: unified)
        }
        guard subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let name, !name.isEmpty
        else { return Content(title: title, subtitle: subtitle) }
        return Content(title: title, subtitle: name)
    }

    private static func sourceName(userInfo: [AnyHashable: Any], sourceNames: [String: [String: String]]) -> String? {
        guard let pairing = userInfo["pairing"] as? String, let pane = userInfo["pane"] as? String, let names = sourceNames[pairing],
              let id = PaneSources.owner(of: pane, among: names.keys)
        else { return nil }
        return names[id]
    }

    /// 其他來源的推播(#1604):主機放的標題是 Agent 代號(沒有 Agent 時是資料夾)、副標題是「主機 · 資料夾」
    /// (沒有 Agent 時只有主機,後台沒有主機名稱時只有資料夾)。代號換成全名,副標題改成「主機 · 來源 · 資料夾」。
    /// 佇列暫停的標題是資料夾、參數是 Tab 名稱,不換標題。只用名稱,不帶對話內容。
    private static func fromSource(
        _ source: String, title: String, subtitle: String, userInfo: [AnyHashable: Any], hostName: String?
    ) -> Content {
        let alert = (userInfo["aps"] as? [AnyHashable: Any])?["alert"] as? [AnyHashable: Any]
        let titleIsAgent = alert?["loc-args"] == nil || PushChatFields.agentArgument(userInfo) != nil
        let current = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let localHost = hostName.flatMap { $0.isEmpty ? nil : $0 }
        var host = localHost
        var folder: String?
        if let split = current.range(of: PushChatFields.separator) {
            host = String(current[..<split.lowerBound])
            folder = String(current[split.upperBound...])
        } else if !current.isEmpty, current != localHost {
            folder = current
        }
        let parts = [host.map(PushChatFields.hostName), source, folder].compactMap { $0 }
        return Content(
            title: titleIsAgent ? AgentNames.fullName(raw: title) ?? title : title,
            subtitle: parts.joined(separator: PushChatFields.separator))
    }
}

extension PushNotificationEnrichment {
    /// 通知帶內容(#961、purrdr.server#70):後台在該配對開了 `includePreview` 時把預覽放進 `aps.alert.body`,
    /// 同時保留 `loc-key` 當備援;兩者並存時 iOS 顯示 loc-key 解析後的固定文字,所以 NSE 把內文換成預覽。
    /// 後台只有旗標開著才帶 `body`,所以有 `body` 就是使用者開了;沒有、空白、與目前內文相同時回 `nil`(不動)。
    /// 上限 200 字元只是防線(後台已限制 100),純文字替換不增加記憶體負擔。
    public static func previewBody(current: String, userInfo: [AnyHashable: Any]) -> String? {
        guard let aps = userInfo["aps"] as? [AnyHashable: Any],
              let alert = aps["alert"] as? [AnyHashable: Any],
              let body = alert["body"] as? String
        else { return nil }
        let trimmed: String = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let capped: String = String(trimmed.prefix(200))
        return capped == current ? nil : capped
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
    /// 「配對雜湊 → 來源 id → 來源顯示名稱」。
    func saveSources(_ names: [String: [String: String]])
    func loadSources() -> [String: [String: String]]
}

/// 存在 `UserDefaults` 套件(正式是 App Group)的對應表。
/// `@unchecked`:唯一的儲存屬性是 `let defaults`,`UserDefaults` 官方文件保證執行緒安全(只是型別沒標 Sendable);沒有其他可變狀態。
public struct UserDefaultsPushHostNames: PushHostNameSharing, @unchecked Sendable {
    public static var appGroupID: String { AppIdentity.current.appGroup }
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

    static let sourcesKey = "push.sourceNames"

    public func saveSources(_ names: [String: [String: String]]) {
        defaults?.set(names, forKey: Self.sourcesKey)
    }

    public func loadSources() -> [String: [String: String]] {
        defaults?.dictionary(forKey: Self.sourcesKey) as? [String: [String: String]] ?? [:]
    }
}
