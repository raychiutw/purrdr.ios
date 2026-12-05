import Foundation

/// context 視窗上限的模型目錄(host#143、ADR-0023):內建一份與主機服務隨版本發行的 `protocol/model-catalog.json` 相同的表
/// (`ContextWindowCatalogTests` 守住一致)。查不到、或同一模型有兩種視窗而分不出來時沒有上限,只顯示 token 數,不猜。
public enum ContextWindowCatalog {
    public struct Entry: Equatable, Sendable {
        public var id: String
        /// 這個模型可能的上限(token 數)。
        public var windows: [Int]

        public init(id: String, windows: [Int]) {
            self.id = id
            self.windows = windows
        }
    }

    public static let builtIn: [Entry] = [
        Entry(id: "claude-fable-5", windows: [1_000_000]),
        Entry(id: "claude-mythos-5", windows: [1_000_000]),
        Entry(id: "claude-opus-5", windows: [1_000_000]),
        Entry(id: "claude-sonnet-5", windows: [1_000_000]),
        Entry(id: "claude-haiku-5", windows: [1_000_000]),
        Entry(id: "claude-opus-4-8", windows: [200_000, 1_000_000]),
        Entry(id: "claude-opus-4-7", windows: [200_000, 1_000_000]),
        Entry(id: "claude-opus-4-6", windows: [200_000, 1_000_000]),
        Entry(id: "claude-opus-4-5", windows: [200_000]),
        Entry(id: "claude-opus-4-1", windows: [200_000]),
        Entry(id: "claude-opus-4", windows: [200_000]),
        Entry(id: "claude-sonnet-4-6", windows: [200_000, 1_000_000]),
        Entry(id: "claude-sonnet-4-5", windows: [200_000, 1_000_000]),
        Entry(id: "claude-sonnet-4", windows: [200_000, 1_000_000]),
        Entry(id: "claude-haiku-4-5", windows: [200_000]),
        Entry(id: "claude-3", windows: [200_000]),
        Entry(id: "gemini-3", windows: [1048576]),
        Entry(id: "gemini-2.5", windows: [1048576]),
    ]

    /// 模型 `model` 在已用 `tokens` 時的視窗上限。id 帶 `[1m]` 是 1M;其餘比對 id 的開頭(後面接 `-`、`[` 或結束),最長的勝出;
    /// 只有一種視窗就是它,有兩種以上取唯一大於等於 `tokens` 的那個,還分不出來是 `nil`。
    public static func limit(forModel model: String?, tokens: Int) -> Int? {
        guard let lowered = model?.lowercased(), !lowered.isEmpty else { return nil }
        if lowered.contains("[1m]") { return 1_000_000 }
        let matched = builtIn.filter { entry in
            guard lowered.hasPrefix(entry.id) else { return false }
            let rest = lowered.dropFirst(entry.id.count)
            return rest.isEmpty || rest.first == "-" || rest.first == "["
        }.max { $0.id.count < $1.id.count }
        guard let windows = matched?.windows, !windows.isEmpty else { return nil }
        if windows.count == 1 { return windows[0] }
        let fitting = windows.filter { $0 >= tokens }
        return fitting.count == 1 ? fitting[0] : nil
    }
}
