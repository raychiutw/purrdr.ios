import Foundation
import Testing

/// 離線內容與 App 鎖(#781):快取的內容只出現在聊天畫面,而每個視窗的根畫面都有 App 鎖遮罩;
/// 鎖定時遮蔽的規則在 `AppLockStateTests.coverRule`,推播導航等解鎖在 `AppLockTests`。
@Suite("離線內容與 App 鎖")
struct OfflineCacheAppLockTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func swiftSources(under folder: URL) -> [(name: String, text: String)] {
        let urls = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return urls.filter { $0.pathExtension == "swift" }.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { (url.lastPathComponent, $0) }
        }
    }

    @Test("每個視窗(WindowGroup)的根畫面都掛 App 鎖遮罩:聊天與離線快取的內容都在視窗裡")
    func everyWindowIsCovered() throws {
        let app = try String(contentsOf: Self.root.appending(path: "src/App/Purrdr/PurrdrApp.swift"), encoding: .utf8)

        let windows = app.components(separatedBy: "WindowGroup(").count - 1
        let covers = app.components(separatedBy: ".appLockCover(root.appLock)").count - 1

        #expect(windows >= 2, "預期掃得到主視窗與 Pane 視窗")
        #expect(covers == windows, "有視窗沒掛 App 鎖遮罩")
    }
}
