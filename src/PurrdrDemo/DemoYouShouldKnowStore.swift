import Foundation

/// Demo 主機的 You Should Know store(#783):主機服務傳輸在記憶體裡讀寫,結束 Demo 或還原後回到範例內容。
struct DemoYouShouldKnowStore {
    var text = DemoFiles.sampleYouShouldKnow
    /// 每次寫入加一;版本只是不透明字串。
    var revision = 0
    /// 第一次寫入前的內容(有值表示 Purrdr 寫過,還原才有事可做)。
    var original: String?

    var version: String { "demo-you-should-know-\(revision)" }
}
