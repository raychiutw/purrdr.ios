import Foundation
import Testing

/// 編輯主機與新增主機引導是 push 頁(#622、spec #612):左上是系統返回鈕,沒有另外的 Cancel,
/// 連線方式用系統 `.inline` Picker,底部不自鋪 `.bar`。唯一自放返回鈕的地方是 iOS 26 的離開確認(`DiscardChangesGuard`)。
@Suite("主機編輯與引導 push 頁用法")
struct HostPushPagesUsageTests {
    @Test("編輯主機與引導沒有 Cancel 鈕、不自己隱藏返回鈕(完成頁除外)")
    func noHandMadeBackOrCancel() throws {
        for name in ["HostEditorView.swift", "AddHostGuideView.swift"] {
            let file = try SourceScan.file(name)
            #expect(!file.contains("placement: .cancellationAction"), "\(name) 左上是系統返回鈕")
            #expect(!file.contains(#""*guide.cancel*""#), "\(name) 不放 Cancel")
            #expect(!file.contains(#""chevron.backward""#), "\(name) 不自己畫返回鈕")
        }
        let editor = try SourceScan.file("HostEditorView.swift")
        #expect(!editor.contains("*navigationBarBackButtonHidden*"), "編輯主機的返回鈕由系統(或 DiscardChangesGuard)負責")
        let guide = try SourceScan.file("AddHostGuideView.swift")
        #expect(
            guide.count("navigationBarBackButtonHidden") == 2 && guide.contains("navigationBarBackButtonHidden(step == .finished)")
                && guide.contains("navigationBarBackButtonHidden(true)"),
            "引導只有主機已存好、沒有上一步的頁可以隱藏返回鈕:完成頁,以及存好後的主機服務頁(#778)")
    }

    @Test("編輯主機有未存修改時離開先確認:用 discardChangesGuard")
    func editorGuardsUnsavedChanges() throws {
        #expect(try SourceScan.file("HostEditorView.swift").contains(".discardChangesGuard(hasChanges: model.hasChanges"))
        #expect(try SourceScan.file("DiscardChangesGuard.swift").contains("navigationBarBackButtonHidden(hasChanges)"), "只有未存修改時才換掉系統返回鈕")
    }

    @Test("連線方式是系統 .inline Picker,不是自畫的勾選列")
    func connectionMethodIsInlinePicker() throws {
        let editor = try SourceScan.file("HostEditorView.swift")
        let picker = try #require(editor.matches(#"Picker("Connection", selection: $model.connectionMethod)"#).first)
        // 樣式修飾要緊跟在這個 Picker 的內容之後(下一個 Picker 之前),不是檔案裡別處的 .inline。
        let rest = Array(editor.tokens[picker.range.upperBound...])
        let nextPicker = SourceSlice(file: editor.name, tokens: rest).matches("Picker(").first?.range.lowerBound ?? rest.count
        #expect(SourceSlice(file: editor.name, tokens: Array(rest[..<nextPicker])).contains(".pickerStyle(.inline)"), "連線方式的 Picker 要是系統 .inline")
        #expect(!editor.contains(#""checkmark""#), "不自己畫勾號")
    }

    @Test("引導每一步由上一頁以 navigationDestination 推出,不自鋪 .bar")
    func guideStepsArePushed() throws {
        let guide = try SourceScan.file("AddHostGuideView.swift")
        #expect(guide.contains(".navigationDestination(isPresented: nextPagePresented)"))
        #expect(!guide.contains(".background(.bar)"))
        #expect(guide.contains(#"DisclosureGroup("Other Ways""#), "進階登入方式用系統 DisclosureGroup")
    }
}
