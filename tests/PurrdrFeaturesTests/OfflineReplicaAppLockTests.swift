import Foundation
import Testing

/// 離線副本與 App 鎖(#781):副本內容只出現在聊天畫面,而每個視窗的根畫面都有 App 鎖遮罩;
/// 鎖定時遮蔽的規則在 `AppLockStateTests.coverRule`,推播導航等解鎖在 `AppLockTests`。
@Suite("離線副本與 App 鎖")
struct OfflineReplicaAppLockTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func swiftSources(under folder: URL) -> [(name: String, text: String)] {
        let urls = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return urls.filter { $0.pathExtension == "swift" }.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { (url.lastPathComponent, $0) }
        }
    }

    @Test("每個視窗(WindowGroup)的根畫面都掛 App 鎖遮罩:聊天與離線副本的內容都在視窗裡")
    func everyWindowIsCovered() throws {
        let app = try String(contentsOf: Self.root.appending(path: "src/App/Purrdr/PurrdrApp.swift"), encoding: .utf8)

        let windows = app.components(separatedBy: "WindowGroup(").count - 1
        let covers = app.components(separatedBy: ".appLockCover(root.appLock)").count - 1

        #expect(windows >= 2, "預期掃得到主視窗與 Pane 視窗")
        #expect(covers == windows, "有視窗沒掛 App 鎖遮罩")
    }

    @Test("讀離線副本只發生在建立聊天 model 時:列表、通知、小工具都不顯示副本內容")
    func replicaIsOnlyReadForTheConversationScreen() {
        let sources = ["src/PurrdrFeatures", "src/PurrdrAgentFeatures", "src/PurrdrNotificationContent", "src/App"]
            .flatMap { Self.swiftSources(under: Self.root.appending(path: $0)) }

        let readers = sources.filter { $0.text.contains("OfflineConversation.read(") }.map { $0.name }

        #expect(sources.count > 50, "預期掃得到原始碼")
        #expect(readers == ["HostMember+Screens.swift"], "只有聊天 model 的工廠可以讀副本:\(readers)")
    }
}
