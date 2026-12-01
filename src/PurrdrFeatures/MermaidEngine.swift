import Foundation
import PurrdrCore

/// 在 JavaScriptCore 執行 pele,把 Mermaid 原始碼變成繪製結果(#771)。
actor MermaidEngine {
    static let shared = MermaidEngine()

    private let cache: MermaidOutcomeCache

    /// `script` 取代內建的 pele(測試用);`timeout` 到了就放棄這次執行。
    init(script: String? = nil, timeout: Duration = .seconds(3), cacheLimit: Int = 32) {
        cache = MermaidOutcomeCache(limit: cacheLimit)
    }

    /// 已算過的結果(列重用時同步取得，高度不跳)。
    nonisolated func cachedOutcome(for source: String) -> MermaidRenderOutcome? {
        nil
    }

    /// 繪製結果;失敗也回原因，不丟例外。
    func render(_ source: String) async -> MermaidRenderOutcome {
        .failed(.engineUnavailable)
    }
}
