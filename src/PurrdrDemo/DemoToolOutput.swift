import Foundation
import PurrdrCore

/// 工具輸出被截斷的 Demo 情境(`-demoLongToolOutput`,#901):全文與摘錄、依 UTF-8 bytes 分頁(同主機服務的規則)。
enum DemoToolOutput {
    static let source = "v1.demo.long-output"
    static let stepCount = 4_000

    /// 全文:每行純 ASCII,最後一行是結語。
    static let full: String = {
        (1...stepCount).map { "[build] step \(String(format: "%04d", $0)) compiling module ... OK" }.joined(separator: "\n")
            + "\n[build] finished: \(stepCount) steps\n"
    }()

    /// 對話紀錄裡留的摘錄(開頭 20 行)。
    static let excerpt: String = full.split(separator: "\n", omittingEmptySubsequences: false).prefix(20).joined(separator: "\n")

    /// 一頁(全文是 ASCII,所以 bytes 與字元一一對應,頁界不會切在字元中間)。
    static func page(offset: Int, maxBytes: Int) -> ToolOutputPage? {
        let bytes = Array(full.utf8)
        guard offset >= 0, offset <= bytes.count else { return nil }
        let end = min(offset + max(maxBytes, 4), bytes.count)
        return ToolOutputPage(
            text: String(decoding: bytes[offset..<end], as: UTF8.self), offset: offset,
            nextOffset: end < bytes.count ? end : nil, totalBytes: bytes.count)
    }
}
