#if canImport(WebKit) && canImport(UIKit)
import PurrdrCore
import UIKit
import WebKit

/// 自製繪製器畫不了的圖(含 `foreignObject`)交給 WebKit 畫成快照(#771)。
/// 不執行 JavaScript、不連網路(CSP 全擋),只顯示 pele 已過濾的 SVG。
@MainActor
enum MermaidWebSnapshot {
    static let loadTimeout: Duration = .seconds(5)

    /// 快照;載入失敗或逾時回 `nil`。
    static func image(svg: String, size: MermaidSize, palette: MermaidPalette) async -> UIImage? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let frame = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let webView = WKWebView(frame: frame, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        let waiter = NavigationWaiter()
        webView.navigationDelegate = waiter
        webView.loadHTMLString(html(svg: svg, palette: palette), baseURL: nil)
        guard await waiter.waitForFinish(timeout: loadTimeout) else { return nil }
        let snapshotConfiguration = WKSnapshotConfiguration()
        snapshotConfiguration.rect = frame
        return try? await webView.takeSnapshot(configuration: snapshotConfiguration)
    }

    private static func html(svg: String, palette: MermaidPalette) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">\
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">\
        <style>:root{\(palette.cssVariables)}html,body{margin:0;padding:0;background:transparent}svg{display:block}</style>\
        </head><body>\(svg)</body></html>
        """
    }
}

/// 等第一次載入完成;失敗或逾時回 false。
@MainActor
private final class NavigationWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var result: Bool?

    func waitForFinish(timeout: Duration) async -> Bool {
        if let result { return result }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                self?.finish(false)
            }
        }
    }

    private func finish(_ succeeded: Bool) {
        guard result == nil else { return }
        result = succeeded
        continuation?.resume(returning: succeeded)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finish(false)
    }
}
#endif
