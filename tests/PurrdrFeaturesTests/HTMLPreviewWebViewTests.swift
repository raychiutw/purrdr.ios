import Foundation
import Testing
import PurrdrCore
import WebKit
@testable import PurrdrFeatures

/// #772 / ADR-0021:預覽的 WKWebView 要與 app 資料隔離,沒有 native bridge,關閉後釋放。
@MainActor
@Suite("HTML 預覽 WebView 設定")
struct HTMLPreviewWebViewTests {
    private final class SpyUserContentController: WKUserContentController {
        var addedHandlerNames: [String] = []
        override func add(_ scriptMessageHandler: any WKScriptMessageHandler, name: String) {
            addedHandlerNames.append(name)
            super.add(scriptMessageHandler, name: name)
        }
        override func add(_ scriptMessageHandler: any WKScriptMessageHandler, contentWorld world: WKContentWorld, name: String) {
            addedHandlerNames.append(name)
            super.add(scriptMessageHandler, contentWorld: world, name: name)
        }
        override func addScriptMessageHandler(_ scriptMessageHandlerWithReply: any WKScriptMessageHandlerWithReply, contentWorld: WKContentWorld, name: String) {
            addedHandlerNames.append(name)
            super.addScriptMessageHandler(scriptMessageHandlerWithReply, contentWorld: contentWorld, name: name)
        }
    }

    @Test("使用非持久的資料儲存,不是 app 預設的那份")
    func usesNonPersistentDataStore() {
        let configuration = HTMLPreviewWebViewConfiguration.make()
        #expect(!configuration.websiteDataStore.isPersistent)
        #expect(configuration.websiteDataStore !== WKWebsiteDataStore.default())
    }

    @Test("每個預覽各自一份資料儲存,不互相共用 cookie")
    func eachPreviewHasItsOwnDataStore() {
        let first = HTMLPreviewWebViewConfiguration.make()
        let second = HTMLPreviewWebViewConfiguration.make()
        #expect(first.websiteDataStore !== second.websiteDataStore)
    }

    @Test("不加任何 script message handler(沒有 native bridge)")
    func addsNoScriptMessageHandlers() {
        let spy = SpyUserContentController()
        let configuration = HTMLPreviewWebViewConfiguration.make(userContentController: spy)
        #expect(spy.addedHandlerNames.isEmpty)
        #expect(configuration.userContentController === spy)
        #expect(configuration.userContentController.userScripts.isEmpty)
    }

    @Test("頁面不能自己開新視窗,也不能自動播放有聲媒體")
    func restrictsPagePrivileges() {
        let configuration = HTMLPreviewWebViewConfiguration.make()
        #expect(!configuration.preferences.javaScriptCanOpenWindowsAutomatically)
        #expect(configuration.mediaTypesRequiringUserActionForPlayback == .all)
        #expect(configuration.defaultWebpagePreferences.allowsContentJavaScript)
    }

    @Test("導覽判斷:對應 HTMLPreviewPolicy 的結果")
    func navigationActionPolicyFollowsPolicy() {
        let allowedSubresource = HTMLPreviewNavigationDelegate.actionPolicy(url: URL(string: "https://unpkg.com/a.js"), isMainFrame: false)
        let blockedSubresource = HTMLPreviewNavigationDelegate.actionPolicy(url: URL(string: "https://evil.com/a.js"), isMainFrame: false)
        let initialLoad = HTMLPreviewNavigationDelegate.actionPolicy(url: URL(string: "about:blank"), isMainFrame: true)
        let linkAway = HTMLPreviewNavigationDelegate.actionPolicy(url: URL(string: "https://unpkg.com/"), isMainFrame: true)
        let missingURL = HTMLPreviewNavigationDelegate.actionPolicy(url: nil, isMainFrame: false)
        #expect(allowedSubresource == .allow)
        #expect(blockedSubresource == .cancel)
        #expect(initialLoad == .allow)
        #expect(linkAway == .cancel)
        #expect(missingURL == .cancel)
    }

    @Test("關閉後釋放:導覽委派清掉,之後載入不做事")
    func tearDownReleasesDelegateAndIgnoresLoads() async {
        let preview = HTMLPreviewWebView()
        #expect(preview.webView.navigationDelegate != nil)
        preview.tearDown()
        #expect(preview.isTornDown)
        #expect(preview.webView.navigationDelegate == nil)
        await preview.load(html: "<p>x</p>")
        #expect(preview.webView.url == nil)
    }

    @Test("內容規則編譯成功(JSON 合法)")
    func contentRuleListCompiles() async throws {
        // 用這次專屬的暫存 store 與識別碼:預設 store 是整個使用者共用的磁碟資料夾,
        // 同時在跑的其他 swift test(別的 worktree、CI 工具)或上次殘留的同名規則會互相干擾移除(曾偶發 WKErrorDomain 8)。
        let directory = FileManager.default.temporaryDirectory.appending(path: "purrdr-rule-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try #require(WKContentRuleListStore(url: directory))
        let compiled = try await store.compileContentRuleList(
            forIdentifier: "purrdr.html-preview.test", encodedContentRuleList: HTMLPreviewPolicy.contentRuleListJSON)
        #expect(compiled != nil)
    }
}
