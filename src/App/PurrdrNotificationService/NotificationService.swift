import PurrdrNotificationContent
import UserNotifications

/// Notification Service Extension(#431):推播到達手機後,依 payload 根層的 `pairing` 查 App Group 裡的
/// 「配對雜湊 → 主機名稱」對應表,把主機名稱填進副標題(新欄位版面為「主機 · Workspace」,#1229;
/// 其他來源的推播另查來源名稱,#1604)。查不到或來不及就原樣送出(薄殼,規則在 `PushNotificationEnrichment`)。
final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        self.contentHandler = contentHandler
        original = request.content
        guard let mutable = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        let names = UserDefaultsPushHostNames()
        let enriched = PushNotificationEnrichment.enriched(
            title: mutable.title, subtitle: mutable.subtitle, userInfo: request.content.userInfo,
            hostNames: names.load(), sourceNames: names.loadSources())
        mutable.title = enriched.title
        mutable.subtitle = enriched.subtitle
        // #1229:內文由 loc-key 與 loc-args 自行組出(Agent 短名),不依賴系統給的 body。
        if let body = PushChatFields.agentBody(userInfo: request.content.userInfo) {
            mutable.body = body
        }
        // #961:後台帶了預覽(使用者在該主機開了「通知帶內容」)就把內文換成預覽。
        if let preview = PushNotificationEnrichment.previewBody(current: mutable.body, userInfo: request.content.userInfo) {
            mutable.body = preview
        }
        contentHandler(mutable)
    }

    /// 系統給的時間快到了:送出原本的內容(沒有副標題)。
    override func serviceExtensionTimeWillExpire() {
        if let contentHandler, let original { contentHandler(original) }
    }
}
