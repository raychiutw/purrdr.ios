#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 對話裡的表格:每一格都完整留在表格的框裡(橫向可以捲動,直向不能被裁掉)。
@Suite(.serialized)
@MainActor
struct ChatTableHeightTests {
    @MainActor
    final class Frames {
        var cells: [Int: CGRect] = [:]
    }

    nonisolated static let progress = """
        | 項目 | 狀態 |
        |---|---|
        | App #768 後續的 iPad 小差異 | 最後檢查 |
        | Web #1926 iPad 版面 | 實作中 |
        | Web #1914 搜尋 | 實作中 |
        | Web #1917 選單 | 實作中 |
        """
    nonisolated static let wide = """
        | 主機 | 狀態 | 版本 | 說明 |
        |:--|:-:|--:|---|
        | Studio Mac | 連線中 | 0.30.0 | 日期放在最前面,含逗號的備註加引號 |
        | Build Box | 離線 | 0.29.1 | 需要處理 BOM 與 CRLF 兩種換行 |
        """

    /// 框寬:比內容窄(橫捲)、剛好比內容寬一點(平均分會折行)、寬很多。
    @Test("每一格都完整留在表格的框裡", arguments: [progress, wide], [300.0, 370.0, 398.0, 460.0, 900.0])
    func cellsStayInsideFrame(markdown: String, width: Double) async throws {
        var parsed: MarkdownTable?
        for case .table(let found) in Markdown.parse(markdown) { parsed = found }
        let table = try #require(parsed)
        let count = table.header.count * (table.rows.count + 1)
        let frames = Frames()
        let host = UIHostingController(
            rootView: TableView(table: table, cellProbe: { frames.cells[$0] = $1 }).frame(width: width).dynamicTypeSize(.xxxLarge))
        host.safeAreaRegions = []
        // 聊天列記住的是還沒顯示時第一次量到的高度。
        let first = host.sizeThatFits(in: CGSize(width: width, height: UIView.layoutFittingExpandedSize.height)).height
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1000, height: 900))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        var previous: [Int: CGRect] = [:]
        let settled = await pollUntil(interval: .milliseconds(100)) {
            window.layoutIfNeeded()
            defer { previous = frames.cells }
            return frames.cells.count == count && frames.cells == previous
        }
        #expect(settled, "只量到 \(frames.cells.count)/\(count) 格")
        let scroll = try #require(ChatBubbleLayoutTests.find(UIScrollView.self, in: window).first)
        let all = frames.cells.values.reduce(CGRect.null) { $0.union($1) }
        #expect(all.minY >= -0.5 && all.maxY <= scroll.bounds.height + 0.5, "直向被裁掉:內容 \(all.minY)...\(all.maxY),框高 \(scroll.bounds.height)")
        #expect(abs(first - all.height) <= 1, "第一次量 \(first),實際需要 \(all.height)")
        #expect(all.minX >= -0.5 && all.maxX <= scroll.contentSize.width + 0.5, "橫向捲不到:內容 \(all.minX)...\(all.maxX),可捲 \(scroll.contentSize.width)")
        #expect(all.maxX >= width - 1, "表格沒有撐滿框:\(all.maxX)")
    }
}
#endif
