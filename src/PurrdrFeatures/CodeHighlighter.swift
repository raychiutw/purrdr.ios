import Foundation
import PurrdrCore
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif

/// 程式碼上色(#769):在背景的 `JSContext` 跑 highlight.js,結果交給核心的 `CodeHighlight` 轉成同色文字段。
/// 同一份程式碼只算一次(有上限的快取);任何失敗都回 `.plain`,畫面照原文顯示。
actor CodeHighlighter {
    static let shared = CodeHighlighter()

    private struct CacheKey: Hashable {
        var language: String
        var code: String
    }

    private static let cacheLimit = 64
    private var cache: [CacheKey: CodeHighlightOutcome] = [:]
    private var cacheOrder: [CacheKey] = []

    func highlight(language: String?, code: String) -> CodeHighlightOutcome {
        if let reason = CodeHighlight.skipReason(language: language, text: code) { return .plain(reason) }
        guard let name = CodeHighlight.normalizedLanguage(language) else { return .plain(.noLanguage) }
        let key = CacheKey(language: name, code: code)
        if let cached = cache[key] { return cached }
        let outcome = run(language: name, code: code)
        cache[key] = outcome
        cacheOrder.append(key)
        if cacheOrder.count > Self.cacheLimit { cache[cacheOrder.removeFirst()] = nil }
        return outcome
    }

    #if canImport(JavaScriptCore)
    private var highlightFunction: JSValue?
    private var loadFailed = false

    private func run(language: String, code: String) -> CodeHighlightOutcome {
        guard let function = loadedFunction() else { return .plain(.failed) }
        guard let result = function.call(withArguments: [code, language]), result.context.exception == nil else {
            return .plain(.failed)
        }
        guard result.isString, let html = result.toString() else { return .plain(.unsupportedLanguage) }
        return CodeHighlight.outcome(source: code, html: html)
    }

    private func loadedFunction() -> JSValue? {
        if let highlightFunction { return highlightFunction }
        guard !loadFailed else { return nil }
        guard let url = Bundle.module.url(forResource: "highlight.min", withExtension: "js", subdirectory: "highlightjs"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let context = JSContext() else {
            loadFailed = true
            return nil
        }
        context.evaluateScript(source)
        // 認不得的語言回 null(畫面顯示原文);ignoreIllegals 讓語法不完整的串流中程式碼不丟例外。
        let function = context.evaluateScript("""
            (function (code, language) {
              if (typeof hljs === 'undefined' || !hljs.getLanguage(language)) { return null; }
              return hljs.highlight(code, { language: language, ignoreIllegals: true }).value;
            })
            """)
        guard context.exception == nil, let function, function.isObject else {
            loadFailed = true
            return nil
        }
        highlightFunction = function
        return function
    }
    #else
    private func run(language: String, code: String) -> CodeHighlightOutcome {
        .plain(.failed)
    }
    #endif
}
