import Foundation
import Testing

/// 確認對話框的按鈕不可寫成 `Task { await model.confirm…() }`(#1002)。
///
/// SwiftUI 的 `confirmationDialog` 在按鈕動作**之後**才把 `isPresented` 設回 false(binding 的 setter 通常會取消確認狀態)。
/// 按鈕丟進 `Task { await … }` 時,Task 開始執行前確認狀態就已被收掉;model 的 `confirm…()` 開頭若 `guard` 那個狀態,
/// 就什麼都不送(#970 的 UI 測試抓到、`HostMenuUITests` 的 Claude Code hook 步驟實測證實)。
/// 慣例:按鈕**同步**呼叫 `accept…()`(同步取走確認狀態,再自己開 Task,例 `ClaudeHooksSettingsModel.acceptInstall()`)。
///
/// 規則(以名稱判斷):`.confirmationDialog` 的動作區塊裡,`Task { await x.confirm…(` 或 `x.accept…(` 一律違規;
/// 確認呼叫不讀會被對話框收掉的狀態(例如參數自己帶著對象)的,在那一行上面寫 `// dialogTask:exempt <原因>`。
@Suite("確認對話框的 Task 寫法")
struct ConfirmationDialogTaskTests {
    static func violations(in file: SourceFile) -> [SourceMatch] {
        file.all.blocks(after: "confirmationDialog").flatMap { block in
            (block.matches("Task { await * . confirm* (") + block.matches("Task { await * . accept* ("))
                .filter { !file.hasComment(containing: "dialogTask:exempt", in: max(1, $0.line - 2) ... $0.line) }
        }
    }

    @Test("沒有確認對話框的按鈕把 confirm／accept 包進 Task")
    func noConfirmationDialogWrapsConfirmInTask() {
        let files = SourceScan.files(.features)
        let dialogs = files.reduce(0) { $0 + $1.count(".confirmationDialog(") }
        #expect(dialogs >= 10, "掃不到確認對話框(掃描規則壞了?)")
        let found = files.flatMap(Self.violations(in:))
        #expect(found.isEmpty, "按鈕要同步呼叫 accept…()(見檔頭說明);確認不讀被收掉的狀態才用 // dialogTask:exempt:\n\(SourceScan.report(found))")
    }

    @Test("掃描:Task 包 confirm 會被抓到,同步 accept 與有豁免註記的會過")
    func scannerCatchesWrappedConfirm() {
        let bad = SourceFile(name: "B.swift", text: """
        content.confirmationDialog("Sure?", isPresented: $p) {
            Button("Yes") { Task { await model.confirmInstall() } }
        }
        """)
        #expect(Self.violations(in: bad).count == 1)
        let multiline = SourceFile(name: "M.swift", text: """
        content.confirmationDialog("Sure?", isPresented: $p, titleVisibility: .visible) {
            Button("Yes") {
                Task {
                    await model.confirm()
                }
            }
        }
        """)
        #expect(Self.violations(in: multiline).count == 1)
        // 沒有前導 `.` 的呼叫(extension 裡直接寫 `confirmationDialog(`,ClaudeHooksSection 就是)
        let bare = SourceFile(name: "R.swift", text: """
        func confirm() -> some View {
            confirmationDialog(title, isPresented: p, titleVisibility: .visible) {
                Button("Go") { Task { await model.confirm() } }
            }
        }
        """)
        #expect(Self.violations(in: bare).count == 1)
        let good = SourceFile(name: "G.swift", text: """
        content.confirmationDialog("Sure?", isPresented: $p) {
            Button("Yes") { model.acceptInstall() }
            // dialogTask:exempt 對象由參數帶著
            Button("Revoke") { Task { await model.confirmRevocation(of: device) } }
        }
        Button("Outside") { Task { await model.confirm() } }
        """)
        #expect(Self.violations(in: good).isEmpty)
    }
}
