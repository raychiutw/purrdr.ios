import Foundation
import PurrdrCore
import Synchronization
import PurrdrNotificationContent
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif

/// 在 JavaScriptCore 執行 pele,把 Mermaid 原始碼變成繪製結果(#771)。
/// 每次執行有時間上限;逾時就丟掉那個執行環境(JavaScriptCore 沒有公開的中止方式),下一張圖換新的。
actor MermaidEngine {
    static let shared = MermaidEngine()

    private let scriptOverride: String?
    private let timeout: Duration
    private let cache: MermaidOutcomeCache
    #if canImport(JavaScriptCore)
    private var worker: MermaidJSWorker?
    #endif

    /// `script` 取代內建的 pele(測試用);`timeout` 到了就放棄這次執行。
    init(script: String? = nil, timeout: Duration = .seconds(3), cacheLimit: Int = 32) {
        scriptOverride = script
        self.timeout = timeout
        cache = MermaidOutcomeCache(limit: cacheLimit)
    }

    /// 已算過的結果(列重用時同步取得，高度不跳)。
    nonisolated func cachedOutcome(for source: String) -> MermaidRenderOutcome? {
        cache.outcome(for: source)
    }

    /// 繪製結果;失敗也回原因，不丟例外。
    func render(_ source: String) async -> MermaidRenderOutcome {
        if let failure = MermaidRender.precheck(source) { return .failed(failure) }
        if let cached = cache.outcome(for: source) { return cached }
        let reply = await run(source)
        let outcome = MermaidRender.outcome(for: reply)
        // 逾時可能是一時忙碌，不記住，之後再看到同一張圖會重試。
        if reply != .timedOut {
            cache.store(outcome, for: source)
        }
        return outcome
    }

    private static let bundledScript: String? = Bundle.module
        .url(forResource: "pele.global", withExtension: "js", subdirectory: "pele")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    #if canImport(JavaScriptCore)
    private func run(_ source: String) async -> MermaidEngineReply {
        let current: MermaidJSWorker
        if let worker {
            current = worker
        } else {
            guard let script = scriptOverride ?? Self.bundledScript else { return .unavailable }
            current = MermaidJSWorker(script: script)
            worker = current
        }
        let reply = await current.render(source, timeout: timeout)
        if reply == .timedOut, worker === current {
            worker = nil
        }
        return reply
    }
    #else
    private func run(_ source: String) async -> MermaidEngineReply {
        .unavailable
    }
    #endif
}

#if canImport(JavaScriptCore)
/// 一個 `JSContext` 與它專用的序列佇列;context 只在這個佇列上用。
private final class MermaidJSWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: AppIdentity.current.queueLabel("mermaid"), qos: .userInitiated)
    private let script: String
    private var renderFunction: JSValue?
    private var loadFailed = false

    /// pele 包一層：一律回 JSON 字串，錯誤帶 PeleError 的 code;字寬交給 Core Text。
    private static let wrapper = """
        (function (source) {
          try {
            var rendered = pele.render(source, {
              images: false,
              links: false,
              measurer: { width: function (text, size, style) { return __purrdrMeasure(String(text), size, style | 0); } }
            });
            return JSON.stringify({ svg: rendered.svg });
          } catch (error) {
            var code = (error && typeof error.code === 'string') ? error.code : null;
            return JSON.stringify({ error: String((error && error.message) || error), code: code });
          }
        })
        """

    init(script: String) {
        self.script = script
    }

    func render(_ source: String, timeout: Duration) async -> MermaidEngineReply {
        let started = ContinuousClock.now
        return await withCheckedContinuation { continuation in
            let once = ResumeOnce()
            queue.async {
                // 計時器在負載高時可能晚於腳本結束才觸發;超過上限才完成的一律算逾時。
                let evaluated = self.evaluate(source)
                let reply = ContinuousClock.now - started >= timeout ? MermaidEngineReply.timedOut : evaluated
                if once.claim() { continuation.resume(returning: reply) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.seconds(timeout)) {
                if once.claim() { continuation.resume(returning: .timedOut) }
            }
        }
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func evaluate(_ source: String) -> MermaidEngineReply {
        guard let function = loadedFunction() else { return .unavailable }
        let result = function.call(withArguments: [source])
        if let exception = function.context.exception {
            function.context.exception = nil
            return .rejected(code: nil, message: exception.toString() ?? "exception")
        }
        guard let result, result.isString, let json = result.toString() else {
            return .rejected(code: nil, message: "no result")
        }
        return MermaidEngineReply(json: json)
    }

    private func loadedFunction() -> JSValue? {
        if let renderFunction { return renderFunction }
        guard !loadFailed, let context = JSContext() else {
            loadFailed = true
            return nil
        }
        let measure: @convention(block) (String, Double, Int) -> Double = { text, size, style in
            MermaidFonts.width(of: text, size: size, style: MermaidTextStyle(rawValue: style))
        }
        context.setObject(unsafeBitCast(measure, to: AnyObject.self), forKeyedSubscript: "__purrdrMeasure" as NSString)
        context.evaluateScript(script)
        let function = context.evaluateScript(Self.wrapper)
        guard context.exception == nil, let function, function.isObject else {
            loadFailed = true
            return nil
        }
        renderFunction = function
        return function
    }
}

/// continuation 只能 resume 一次:執行結果與逾時誰先到用誰。
private final class ResumeOnce: Sendable {
    private let resumed = Mutex(false)

    func claim() -> Bool {
        resumed.withLock { alreadyResumed in
            defer { alreadyResumed = true }
            return !alreadyResumed
        }
    }
}
#endif
