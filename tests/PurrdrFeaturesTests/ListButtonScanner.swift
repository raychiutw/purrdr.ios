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
    /// `anywhere` 模式(不限清單內)只排除系統自己畫的容器;sheet、overlay 等是內容,不排除。
    private static let anywhereSystemDrawnPrefixes = [
        "ToolbarItem", "toolbar", "swipeActions", "contextMenu", "listContextMenu", "alert", "confirmationDialog",
    ]
    /// 閉包寫成引數的標籤(`Menu("x", content: { … })`):這種大括號屬於外層呼叫。
    private static let closureArgumentLabels: Set<String> = ["content", "actions", "message"]

    private struct Frame {
        var opensList: Bool
        var systemDrawn: Bool
        /// `var name: some View {` 計算屬性的名稱(#849)。
        var propertyName: String?
    }

    /// `src/PurrdrFeatures` 裡清單內的 Button(包含破壞性與 cancel;呼叫端自己篩)。
    static func listButtons() -> [ListButton] {
        SourceScan.files(.features).flatMap { scan($0) }
    }

    /// 不在 List 內、而是寫在 `var x: some View` 計算屬性裡,且該屬性被同檔案的 List／Form／Section 內引用的 Button(#849)。
    static func computedPropertyButtons() -> [ListButton] {
        SourceScan.files(.features).flatMap { file in
            let inList = Set(scan(file).map(\.line))
            return scan(file, includingComputedProperties: true).filter { !inList.contains($0.line) }
        }
    }

    /// `src/PurrdrFeatures` 裡所有不在系統容器(選單、swipe、對話框、toolbar)內的 Button,不限清單(#859)。
    static func contentButtons() -> [ListButton] {
        SourceScan.files(.features).flatMap { scan($0, anywhere: true) }
    }

    /// 掃單一檔案(合成原始碼的測試也用這個)。`includingComputedProperties` 時,被清單引用的計算屬性裡的 Button 也算;
    /// `anywhere` 時不要求在 List／Form／Section 內。
    static func scan(_ file: SourceFile, includingComputedProperties: Bool = false, anywhere: Bool = false) -> [ListButton] {
        let tokens = file.tokens
        var buttons: [ListButton] = []
        var propertyButtons: [(name: String, button: ListButton)] = []
        var identifiersInList: Set<String> = []
        var stack: [Frame] = []
        for index in tokens.indices {
            let token = tokens[index]
            if includingComputedProperties, token.kind == .identifier, stack.contains(where: \.opensList) {
                identifiersInList.insert(token.text)
            }
            if token.kind == .punctuation, token.text == "{" {
                stack.append(frame(opening: index, in: tokens, anywhere: anywhere))
            } else if token.kind == .punctuation, token.text == "}", !stack.isEmpty {
                stack.removeLast()
            } else if token.kind == .identifier, token.text == "Button", index + 1 < tokens.count,
                      tokens[index + 1].text == "(" || tokens[index + 1].text == "{",
                      index == 0 || tokens[index - 1].line < token.line,
                      anywhere || stack.contains(where: \.opensList), !stack.contains(where: \.systemDrawn) {
                buttons.append(button(at: index, in: file))
            } else if includingComputedProperties, token.kind == .identifier, token.text == "Button", index + 1 < tokens.count,
                      tokens[index + 1].text == "(" || tokens[index + 1].text == "{",
                      index == 0 || tokens[index - 1].line < token.line,
                      !stack.contains(where: \.systemDrawn),
                      let name = stack.last(where: { $0.propertyName != nil })?.propertyName {
                propertyButtons.append((name, button(at: index, in: file)))
            }
        }
        guard includingComputedProperties else { return buttons }
        return propertyButtons.filter { identifiersInList.contains($0.name) }.map(\.button)
    }

    /// 這個 `{` 屬於哪種容器:往前找呼叫名稱(略過一組小括號,或閉包引數所屬的外層呼叫)。
    private static func frame(opening brace: Int, in tokens: [SourceToken], anywhere: Bool) -> Frame {
        guard let name = calleeName(before: brace, in: tokens) else { return Frame(opensList: false, systemDrawn: false, propertyName: nil) }
        return Frame(
            opensList: listOpeners.contains(name),
            systemDrawn: name == "Menu" || (anywhere ? anywhereSystemDrawnPrefixes : systemDrawnPrefixes).contains { name.hasPrefix($0) },
            propertyName: computedPropertyName(before: brace, in: tokens))
    }

    /// `var name: some View {` 的 `name`;`body` 不算(整個畫面本身)。
    private static func computedPropertyName(before brace: Int, in tokens: [SourceToken]) -> String? {
        guard brace >= 5, tokens[brace - 1].text == "View", tokens[brace - 2].text == "some", tokens[brace - 3].text == ":",
              tokens[brace - 4].kind == .identifier, tokens[brace - 5].text == "var", tokens[brace - 4].text != "body" else { return nil }
        return tokens[brace - 4].text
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
