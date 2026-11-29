import Foundation

/// 原始碼掃描:找出 `src/PurrdrFeatures` 裡位於 List／Section(清單)內的 Button(#639)。
/// 以大括號深度追蹤區塊(用 `SourceScan` 的 token,註解與字串不會干擾配對),祖先有 Menu／swipeActions／contextMenu／
/// toolbar／alert／confirmationDialog 等系統自己畫的容器就不算清單列(不改)。守門測試共用,新增的動作列會被自動發現。
struct ListButton {
    let file: String
    /// 1 起算的行號。
    let line: Int
    /// `Button(…)` 的引數(含 `role:`);沒有小括號的 `Button { … }` 是空的。
    let head: SourceSlice
    /// Button 起頭到修飾鏈結束(含引數、label 閉包與後面的 `.modifier(…)`)。
    let text: SourceSlice
    /// `text` 涵蓋的行號範圍,找豁免註解(`// listAction:exempt`)用。
    let lines: ClosedRange<Int>
    let comments: [SourceComment]

    var location: String { "\(file):\(line)" }
    var isDestructive: Bool { head.contains("role: .destructive") }
    var isCancel: Bool { head.contains("role: .cancel") }

    /// 按鈕涵蓋範圍內有沒有包含這段文字的註解。
    func hasComment(containing marker: String) -> Bool {
        comments.contains { lines.contains($0.line) && $0.text.contains(marker) }
    }
}

enum ListButtonScanner {
    private static let listOpeners: Set<String> = ["List", "Form", "Section"]
    private static let systemDrawnPrefixes = [
        "ToolbarItem", "toolbar", "swipeActions", "contextMenu", "alert", "confirmationDialog",
        "sheet", "fullScreenCover", "popover", "overlay", "safeAreaInset", "background",
    ]
    /// 閉包寫成引數的標籤(`Menu("x", content: { … })`):這種大括號屬於外層呼叫。
    private static let closureArgumentLabels: Set<String> = ["content", "actions", "message"]

    private struct Frame {
        var opensList: Bool
        var systemDrawn: Bool
    }

    /// `src/PurrdrFeatures` 裡清單內的 Button(包含破壞性與 cancel;呼叫端自己篩)。
    static func listButtons() -> [ListButton] {
        SourceScan.files(.features).flatMap(scan)
    }

    /// 掃單一檔案(合成原始碼的測試也用這個)。
    static func scan(_ file: SourceFile) -> [ListButton] {
        let tokens = file.tokens
        var buttons: [ListButton] = []
        var stack: [Frame] = []
        for index in tokens.indices {
            let token = tokens[index]
            if token.kind == .punctuation, token.text == "{" {
                stack.append(frame(opening: index, in: tokens))
            } else if token.kind == .punctuation, token.text == "}", !stack.isEmpty {
                stack.removeLast()
            } else if token.kind == .identifier, token.text == "Button", index + 1 < tokens.count,
                      tokens[index + 1].text == "(" || tokens[index + 1].text == "{",
                      index == 0 || tokens[index - 1].line < token.line,
                      stack.contains(where: \.opensList), !stack.contains(where: \.systemDrawn) {
                buttons.append(button(at: index, in: file))
            }
        }
        return buttons
    }

    /// 這個 `{` 屬於哪種容器:往前找呼叫名稱(略過一組小括號,或閉包引數所屬的外層呼叫)。
    private static func frame(opening brace: Int, in tokens: [SourceToken]) -> Frame {
        guard let name = calleeName(before: brace, in: tokens) else { return Frame(opensList: false, systemDrawn: false) }
        return Frame(
            opensList: listOpeners.contains(name),
            systemDrawn: name == "Menu" || systemDrawnPrefixes.contains { name.hasPrefix($0) })
    }

    private static func calleeName(before brace: Int, in tokens: [SourceToken]) -> String? {
        guard brace > 0 else { return nil }
        var cursor = brace - 1
        if tokens[cursor].text == ")" {
            guard let open = SourceScanner.opener(of: cursor, in: tokens), open > 0 else { return nil }
            cursor = open - 1
        } else if tokens[cursor].text == ":", cursor >= 1, closureArgumentLabels.contains(tokens[cursor - 1].text) {
            // 閉包是外層呼叫的引數:找最近一個還沒收起來的 `(`。
            var depth = 0
            var probe = cursor
            while probe > 0 {
                probe -= 1
                if tokens[probe].text == ")" { depth += 1 }
                if tokens[probe].text == "(" {
                    if depth == 0 { cursor = probe - 1; break }
                    depth -= 1
                }
            }
        }
        guard cursor >= 0, tokens[cursor].kind == .identifier else { return nil }
        return tokens[cursor].text
    }

    private static func button(at index: Int, in file: SourceFile) -> ListButton {
        let tokens = file.tokens
        var cursor = index + 1
        var head: [SourceToken] = []
        if tokens[cursor].text == "(", let close = SourceScanner.closer(of: cursor, in: tokens) {
            head = Array(tokens[cursor ... close])
            cursor = close + 1
        }
        cursor = skipClosures(from: cursor, in: tokens)
        while cursor + 1 < tokens.count, tokens[cursor].text == ".", tokens[cursor + 1].kind == .identifier {
            cursor += 2
            if cursor < tokens.count, tokens[cursor].text == "(", let close = SourceScanner.closer(of: cursor, in: tokens) { cursor = close + 1 }
            cursor = skipClosures(from: cursor, in: tokens)
        }
        let text = Array(tokens[index ..< cursor])
        return ListButton(
            file: file.name, line: tokens[index].line,
            head: SourceSlice(file: file.name, tokens: head), text: SourceSlice(file: file.name, tokens: text),
            lines: tokens[index].line ... (text.last?.line ?? tokens[index].line), comments: file.comments)
    }

    /// 略過尾隨閉包,包含帶標籤的第二個閉包(`} label: { … }`)。
    private static func skipClosures(from start: Int, in tokens: [SourceToken]) -> Int {
        var cursor = start
        while cursor < tokens.count {
            if tokens[cursor].text == "{", let close = SourceScanner.closer(of: cursor, in: tokens) {
                cursor = close + 1
            } else if cursor + 2 < tokens.count, tokens[cursor].kind == .identifier, tokens[cursor + 1].text == ":",
                      tokens[cursor + 2].text == "{", let close = SourceScanner.closer(of: cursor + 2, in: tokens) {
                cursor = close + 1
            } else {
                break
            }
        }
        return cursor
    }
}
