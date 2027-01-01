import PurrdrCore
import SwiftTerm

extension Terminal {
    /// 模擬器裡一段範圍(buffer 絕對座標,`end.col` 不含)的列;不給就是整個 buffer(歷史加畫面)。
    package func softWrapRows(from start: Position? = nil, to end: Position? = nil) -> [TerminalSoftWrap.Row] {
        var rows: [TerminalSoftWrap.Row] = []
        var index = start?.row ?? 0
        while end.map({ index <= $0.row }) ?? true, let line = getScrollInvariantLine(row: index + buffer.totalLinesTrimmed) {
            func string(_ from: Int, _ to: Int) -> String {
                line.translateToString(startCol: from, endCol: to, skipNullCellsFollowingWide: true, characterProvider: getCharacter(for:))
            }
            let first = index == start?.row ? min(max(start?.col ?? 0, 0), line.count) : 0
            let last = index == end?.row ? min(max(end?.col ?? line.count, first), line.count) : line.count
            rows.append(TerminalSoftWrap.Row(
                text: string(0, line.count), selected: string(first, last), isWrapped: line.isWrapped,
                startsWide: line.count > 0 && line[0].width == 2))
            index += 1
        }
        return rows
    }
}
