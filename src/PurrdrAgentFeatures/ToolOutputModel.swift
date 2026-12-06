import Foundation
import Observation
import PurrdrCore

/// 把分頁收到的文字依行切成固定行數的區塊(給畫面一塊一個 `Text`,惰性顯示);頁界切在一行中間時,
/// 殘行留到下一頁接上,所以區塊不會在行中間斷開。純值,在背景執行。
package struct ToolOutputChunker: Sendable {
    /// 每塊最多的行數。
    package static let linesPerChunk = 100
    private var carry = ""
    private var pendingLines: [Substring] = []

    /// 加入一頁;回傳湊滿的區塊。`final` 為真時殘行與不足一塊的行也交出。
    package init() {}

    package mutating func append(_ text: String, final: Bool) -> [String] {
        let combined = carry + text
        var lines = combined.split(separator: "\n", omittingEmptySubsequences: false)
        // 最後一段若沒有換行結尾就是殘行(split 的最後一項);final 時它就是最後一行。
        carry = final ? "" : String(lines.removeLast())
        var chunks: [String] = []
        var current = pendingLines
        pendingLines = []
        for (index, line) in lines.enumerated() {
            current.append(line)
            let isLast = index == lines.count - 1
            // 每行補回換行(最後一行在 final 時沒有後續換行,保持原樣)。
            if current.count >= Self.linesPerChunk {
                chunks.append(Self.join(current, endsWithNewline: !(isLast && final)))
                current = []
            }
        }
        if final {
            if !current.isEmpty { chunks.append(Self.join(current, endsWithNewline: false)) }
        } else {
            pendingLines = current
        }
        return chunks.filter { !$0.isEmpty }
    }

    private static func join(_ lines: [Substring], endsWithNewline: Bool) -> String {
        lines.joined(separator: "\n") + (endsWithNewline ? "\n" : "")
    }
}

/// 一則被截斷工具輸出的全文讀取(#901):展開後按「讀取全文」才開始,經 `conversation.tool_output` 分頁依序讀回。
/// 分段與記憶體上限都在這裡:單頁大小固定、累計超過 `memoryLimitBytes` 就停下並標示(保留已載入的部分),
/// 文字切段在背景做,主執行緒只接小塊;取消(離開畫面)停止請求,已載入的保留,再次 `load()` 從中斷的位置繼續。
@MainActor
@Observable
public final class ToolOutputModel {
    public enum Phase: Equatable, Sendable {
        case idle
        case loading
        /// 全文載入完成。
        case loaded
        /// 超過記憶體上限,只載入了前面一部分。
        case limited
        case failed(DisplayedError)
    }

    public typealias PageReader = @Sendable (_ offset: Int, _ maxBytes: Int) async throws -> ToolOutputPage

    /// 預設單頁大小:256 KiB(主機上限 1 MiB;小一點進度更新更頻繁、取消更快)。
    public static let defaultPageBytes = 256 << 10
    /// 預設記憶體上限:8 MiB 的文字。
    public static let defaultMemoryLimitBytes = 8 << 20

    public private(set) var phase: Phase = .idle
    /// 已載入的區塊(依行分組,畫面惰性顯示)。
    public private(set) var chunks: [String] = []
    /// 已收到的 bytes 與全文 bytes(主機回報,讀到第一頁才知道;之前為 0)。
    public private(set) var loadedBytes = 0
    public private(set) var totalBytes = 0

    /// 進度 0…1;還不知道總量時為 `nil`。
    public var progress: Double? { totalBytes > 0 ? min(1, Double(loadedBytes) / Double(totalBytes)) : nil }

    private let pageBytes: Int
    private let memoryLimitBytes: Int
    private let readPage: PageReader
    @ObservationIgnored private var nextOffset = 0
    @ObservationIgnored private var chunker = ToolOutputChunker()
    @ObservationIgnored private var isRunning = false

    public init(
        pageBytes: Int = ToolOutputModel.defaultPageBytes, memoryLimitBytes: Int = ToolOutputModel.defaultMemoryLimitBytes,
        readPage: @escaping PageReader
    ) {
        self.pageBytes = ToolOutputLimits.clampedPageBytes(pageBytes)
        self.memoryLimitBytes = memoryLimitBytes
        self.readPage = readPage
    }

    /// 從目前進度往後讀到結束、失敗、取消或達到上限。已載入完(或達上限)不再請求;同時只有一個在跑。
    public func load() async {
        guard !isRunning, phase != .loaded, phase != .limited else { return }
        isRunning = true
        phase = .loading
        defer { isRunning = false }
        do {
            while true {
                try Task.checkCancellation()
                let page = try await readPage(nextOffset, pageBytes)
                try Task.checkCancellation()
                // 先驗證再收這一頁:有問題的頁不能留下半截內容(重試才不會重複一段)。
                guard page.offset == nextOffset else { throw ToolOutputError.outOfOrder }
                if let next = page.nextOffset, next <= nextOffset { throw ToolOutputError.noProgress }
                let isLast = page.nextOffset == nil
                let reachesLimit = !isLast && loadedBytes + page.text.utf8.count >= memoryLimitBytes
                let final = isLast || reachesLimit
                let pending = chunker
                let (newChunks, updated) = await Task.detached(priority: .userInitiated) {
                    var copy = pending
                    return (copy.append(page.text, final: final), copy)
                }.value
                // 背景切段期間若被取消,這一頁丟掉、下次從同一個 offset 重讀。
                try Task.checkCancellation()
                chunker = updated
                chunks.append(contentsOf: newChunks)
                loadedBytes += page.text.utf8.count
                totalBytes = page.totalBytes
                if let next = page.nextOffset { nextOffset = next }
                if isLast {
                    phase = .loaded
                    return
                }
                if reachesLimit {
                    phase = .limited
                    return
                }
            }
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(DisplayedError(error: error))
        }
    }
}

/// 主機回的頁不照順序或沒有前進(協定保證不會發生,擋住無限迴圈)。
enum ToolOutputError: Error {
    case outOfOrder
    case noProgress
}
