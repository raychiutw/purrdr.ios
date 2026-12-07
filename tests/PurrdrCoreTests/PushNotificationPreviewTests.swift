import Foundation
import PurrdrNotificationContent
import Testing

/// #961:alert 同時有 `body` 與 `loc-key` 時 iOS 顯示 loc-key 的結果,NSE 把後台放在 `aps.alert.body` 的預覽換進內文。
@Suite("PushNotificationPreview")
struct PushNotificationPreviewTests {
    private func info(alert: Any?) -> [AnyHashable: Any] {
        guard let alert else { return ["aps": [String: Any]()] }
        return ["aps": ["alert": alert]]
    }

    @Test("alert 有 body:內文換成預覽")
    func usesPreview() {
        let userInfo = info(alert: ["body": "Fixed the login bug", "loc-key": "AGENT_DONE"])
        #expect(PushNotificationEnrichment.previewBody(current: "Agent finished.", userInfo: userInfo) == "Fixed the login bug")
    }

    @Test("沒有 body、空白 body、非字串、沒有 alert 或 alert 是字串:不動")
    func ignoresMissing() {
        #expect(PushNotificationEnrichment.previewBody(current: "x", userInfo: info(alert: ["loc-key": "K"])) == nil)
        #expect(PushNotificationEnrichment.previewBody(current: "x", userInfo: info(alert: ["body": "  \n"])) == nil)
        #expect(PushNotificationEnrichment.previewBody(current: "x", userInfo: info(alert: ["body": 5])) == nil)
        #expect(PushNotificationEnrichment.previewBody(current: "x", userInfo: info(alert: nil)) == nil)
        #expect(PushNotificationEnrichment.previewBody(current: "x", userInfo: info(alert: "plain text")) == nil)
        #expect(PushNotificationEnrichment.previewBody(current: "x", userInfo: [:]) == nil)
    }

    @Test("內文已經是預覽:不重複設定")
    func alreadyApplied() {
        let userInfo = info(alert: ["body": "Done", "loc-key": "K"])
        #expect(PushNotificationEnrichment.previewBody(current: "Done", userInfo: userInfo) == nil)
    }

    @Test("預覽只留 200 字元以內,頭尾空白修掉")
    func trimsAndCaps() {
        let long = String(repeating: "a", count: 300)
        let result = PushNotificationEnrichment.previewBody(current: "x", userInfo: info(alert: ["body": "  " + long + " "]))
        #expect(result?.count == 200)
    }
}
