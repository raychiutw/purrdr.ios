import Foundation
import PurrdrCore
import WebKit

/// 預覽用 `WKWebViewConfiguration` 的建構函式(ADR-0021):非持久資料儲存、沒有 native bridge。
@MainActor
public enum HTMLPreviewWebViewConfiguration {
    /// 每次建立都是全新的非持久資料儲存,不共用 cookie 與儲存空間;不加任何 script message handler。
    public static func make(userContentController: WKUserContentController = WKUserContentController()) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        configuration.userContentController = userContentController
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        return configuration
    }
}

/// 把每個請求交給 `HTMLPreviewPolicy` 判斷,不在允許清單的一律取消。
public final class HTMLPreviewNavigationDelegate: NSObject, WKNavigationDelegate {
    /// 導覽判斷;沒有網址一律取消。
    public static func actionPolicy(url: URL?, isMainFrame: Bool) -> WKNavigationActionPolicy {
        guard let url else { return .cancel }
        let decision = isMainFrame ? HTMLPreviewPolicy.decideMainFrameNavigation(url) : HTMLPreviewPolicy.decide(url)
        return decision == .allow ? .allow : .cancel
    }

    public func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        decisionHandler(Self.actionPolicy(url: navigationAction.request.url, isMainFrame: isMainFrame))
    }
}

/// 一個 HTML 預覽的 WebView 與生命週期;關閉預覽時呼叫 `tearDown()` 釋放。
@MainActor
public final class HTMLPreviewWebView {
    private static let ruleListIdentifier = "purrdr.html-preview.v1"

    public let webView: WKWebView
    public private(set) var isTornDown = false
    private let navigationDelegate = HTMLPreviewNavigationDelegate()

    public init() {
        webView = WKWebView(frame: .zero, configuration: HTMLPreviewWebViewConfiguration.make())
        webView.navigationDelegate = navigationDelegate
    }

    /// 先套用允許清單規則再載入;規則編譯失敗就不載入(寧可不顯示也不放行)。
    public func load(html: String) async {
        guard !isTornDown else { return }
        let ruleList = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: Self.ruleListIdentifier, encodedContentRuleList: HTMLPreviewPolicy.contentRuleListJSON)
        guard !isTornDown, let ruleList else { return }
        webView.configuration.userContentController.add(ruleList)
        webView.loadHTMLString(html, baseURL: nil)
    }

    /// 停止載入、清掉規則與委派;之後的 `load` 不做事。
    public func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeAllContentRuleLists()
        // 載入過內容才換成空白頁停掉腳本;沒載入過的 WKWebView 不該因此有 url(about:blank)。
        if webView.url != nil { webView.loadHTMLString("", baseURL: nil) }
        webView.removeFromSuperview()
    }
}
