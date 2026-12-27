import SwiftUI

/// 表格的排版:子視圖是一列一列的儲存格,每列 `columns` 格。
/// 每欄先拿到放得下最長一格(不折行)的寬度,框更寬時多出來的平均分給各欄;所以高度和框寬無關,
/// 聊天列第一次量到的高度就是最後的高度。內容比框寬時整個表格更寬,由外面橫捲。
struct TableGridLayout: Layout {
    let columns: Int
    /// 框的寬度:表格至少這麼寬。
    var minimumWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let grid = measure(subviews)
        return CGSize(width: grid.widths.reduce(0, +), height: grid.heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let grid = measure(subviews)
        var y = bounds.minY
        for (row, height) in grid.heights.enumerated() {
            var x = bounds.minX
            for (column, width) in grid.widths.enumerated() {
                let index = row * columns + column
                guard index < subviews.count else { return }
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
                x += width
            }
            y += height
        }
    }

    private func measure(_ subviews: Subviews) -> (widths: [CGFloat], heights: [CGFloat]) {
        guard columns > 0, !subviews.isEmpty else { return ([], []) }
        var widths = [CGFloat](repeating: 0, count: columns)
        var heights = [CGFloat](repeating: 0, count: (subviews.count + columns - 1) / columns)
        for (index, subview) in subviews.enumerated() {
            let ideal = subview.sizeThatFits(.unspecified)
            // 無條件進位:寬度少一點點就會折行。
            widths[index % columns] = max(widths[index % columns], ideal.width.rounded(.up))
            heights[index / columns] = max(heights[index / columns], ideal.height.rounded(.up))
        }
        let extra = max(0, minimumWidth - widths.reduce(0, +)) / CGFloat(columns)
        return (widths.map { $0 + extra }, heights)
    }
}
