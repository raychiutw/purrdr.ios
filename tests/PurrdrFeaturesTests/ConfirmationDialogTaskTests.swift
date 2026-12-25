import Foundation
import Testing

/// 確認對話框的按鈕不可寫成 `Task { await model.confirm…() }`(#1002)。
///
/// SwiftUI 的 `confirmationDialog` 在按鈕動作**之後**才把 `isPresented` 設回 false(binding 的 setter 通常會取消確認狀態)。
/// 按鈕丟進 `Task { … }` 時,Task 開始執行前確認狀態就已被收掉;model 的 `confirm…()` 開頭若 `guard` 那個狀態,
/// 就什麼都不送(#970 的 UI 測試抓到、`HostMenuUITests` 的 Claude Code hook 步驟實測證實)。
/// 慣例:按鈕**同步**呼叫 `accept…()`(同步取走確認狀態,再自己開 Task,例 `ClaudeHooksSettingsModel.acceptInstall()`)。
///
/// 規則:`confirmationDialog` 動作區塊裡的任何 `Task { … }`(不論 `await`、`@MainActor in`、`_ =`、多行、夾其他敘述),
/// 只要閉包裡呼叫名稱以 `confirm`／`accept` 開頭的方法(`x.confirm…(`、`x.accept…(`)就違規。
/// `accept…()` 是同步函式,放進 Task 一樣會晚於對話框收起,所以也算。
///
/// 豁免:確認呼叫不讀會被對話框收掉的狀態(例如對象由參數帶著)時,在 `Task` 那行或緊接的上一行寫
/// `// dialogTask:exempt <原因> test:<測試函式名>`;`test:` 指的測試必須存在(守門會找),
/// 該測試要證明「確認狀態先被收掉、再呼叫仍然生效」,豁免才不是憑空說的。
///
/// 覆蓋限制(誠實寫明):
/// - 以名稱判斷。換動詞命名的同型寫法(`setChannel`、`updateNow`、`signOut`、`forceQuit`…)抓不到;審查已逐一核對這幾個目前皆無害
///   (用 `presenting:`／參數帶對象,或 model 方法不讀會被收掉的狀態)。新增這類呼叫時要自己確認 model 開頭沒有 guard 對話框狀態。
/// - 只看 dialog 動作閉包內的直接寫法;按鈕呼叫 view 上的 helper 再由 helper 開 Task(例如 `action: confirmTurnOff`)抓不到。
/// - 只掃 `confirmationDialog`,不掃 `.alert`:`.alert` 的 binding setter 寫成空的(`set: { _ in }`,#22 地雷的既有寫法),
///   狀態不會先被收掉,`Task { await model.confirm() }` 在 alert 裡可行;
///   YouShouldKnowViews 與 Agent 整合的同意已改同步 `acceptConsent()`,Codex 啟動器已改統一同意 sheet,#1262);`.alert` 若改成會取消狀態的 setter 就會落入同一個坑,改時要同步改按鈕。
@Suite("確認對話框的 Task 寫法")
struct ConfirmationDialogTaskTests {
    struct Violation { var match: SourceMatch; var exemptTest: String? }

    static func violations(in file: SourceFile) -> [SourceMatch] { findings(in: file).filter { $0.exemptTest == nil }.map(\.match) }

    /// 所有命中(含豁免的,`exemptTest` 是豁免註記指定的測試名;沒有註記是 nil)。
    static func findings(in file: SourceFile) -> [Violation] {
        var result: [Violation] = []
        for block in file.all.blocks(after: "confirmationDialog") {
            let t = block.tokens
            for i in t.indices where t[i].kind == .identifier && t[i].text == "Task" {
                var cursor = i + 1
                if cursor < t.count, t[cursor].text == "(", let close = SourceScanner.closer(of: cursor, in: t) { cursor = close + 1 }
                guard cursor < t.count, t[cursor].text == "{", let end = SourceScanner.closer(of: cursor, in: t) else { continue }
                for j in cursor ..< end
                where t[j].kind == .identifier && (t[j].text.hasPrefix("confirm") || t[j].text.hasPrefix("accept"))
                    && j > 0 && t[j - 1].text == "." && j + 1 < t.count && t[j + 1].text == "(" {
                    let exempt = file.comments.first {
                        $0.text.contains("dialogTask:exempt") && ((t[i].line - 1) ... t[j].line).contains($0.line)
                    }
                    let test = exempt.flatMap { comment in
                        comment.text.components(separatedBy: "test:").dropFirst().first?
                            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).first.map(String.init)
                    }
                    result.append(Violation(match: SourceMatch(file: file.name, line: t[j].line, range: j ..< j + 1), exemptTest: exempt == nil ? nil : (test ?? "")))
                }
            }
        }
        return result
    }

    @Test("沒有確認對話框的按鈕把 confirm／accept 包進 Task")
    func noConfirmationDialogWrapsConfirmInTask() {
        let files = SourceScan.files(.features)
        let dialogs = files.reduce(0) { $0 + $1.count(".confirmationDialog(") }
        #expect(dialogs >= 10, "掃不到確認對話框(掃描規則壞了?)")
        let found = files.flatMap(Self.violations(in:))
        let testFiles = SourceScan.files(.featuresTests)
        let hollow = files.flatMap(Self.findings(in:)).filter { finding in
            guard let name = finding.exemptTest else { return false }
            return name.isEmpty || !testFiles.contains { $0.contains("func \(name) (") }
        }.map(\.match)
        #expect(hollow.isEmpty, "豁免要寫 test:<測試函式名>,且那個測試要存在:\n\(SourceScan.report(hollow))")
        #expect(found.isEmpty, "按鈕要同步呼叫 accept…()(見檔頭說明);確認不讀被收掉的狀態才用 // dialogTask:exempt:\n\(SourceScan.report(found))")
    }

    @Test("掃描:各種 Task 寫法都會抓到,同步 accept、dialog 外與有豁免註記的會過")
    func scannerCatchesWrappedConfirm() {
        func count(_ body: String, dialog: String = "content.confirmationDialog(\"Sure?\", isPresented: $p)") -> Int {
            Self.violations(in: SourceFile(name: "T.swift", text: "\(dialog) {\n\(body)\n}")).count
        }
        #expect(count(#"Button("Yes") { Task { await model.confirmInstall() } }"#) == 1)
        #expect(count("Button(\"Yes\") {\n Task {\n await model.confirm()\n }\n}") == 1)
        #expect(count(#"Button("Yes") { Task { @MainActor in await model.confirm() } }"#) == 1)
        #expect(count(#"Button("Yes") { Task { _ = await model.confirm() } }"#) == 1)
        #expect(count("Button(\"Yes\") { Task {\n log()\n let ok = await model.confirmInstall()\n use(ok)\n } }") == 1)
        // accept 是同步函式,放進 Task 一樣晚於對話框收起(規則之前自相矛盾、永遠不命中)
        #expect(count(#"Button("Yes") { Task { model.acceptInstall() } }"#) == 1)
        #expect(count(#"Button("Yes") { Task { await model.acceptTurnOff()?.value } }"#) == 1)
        // 沒有前導 `.` 的呼叫(extension 裡直接寫 `confirmationDialog(`,曾經的 ClaudeHooksSection 就是)
        #expect(count(#"Button("Go") { Task { await model.confirm() } }"#, dialog: "confirmationDialog(title, isPresented: p)") == 1)
        // 通過:同步 accept、不是 confirm／accept 開頭的、在 dialog 外面的 Task
        #expect(count(#"Button("Yes") { model.acceptInstall() }"#) == 0)
        #expect(count(#"Button("Yes") { Task { await model.updateNow() } }"#) == 0)
        let outside = SourceFile(name: "O.swift", text: """
        content.confirmationDialog("Sure?", isPresented: $p) { Button("Yes") { go() } }
        Button("Outside") { Task { await model.confirm() } }
        """)
        #expect(Self.violations(in: outside).isEmpty)
    }

    @Test("掃描:豁免註記放在 Task 那行或緊接的上一行才算,並帶出指定的測試名")
    func exemptionNeedsCommentAndNamesTest() throws {
        let file = SourceFile(name: "E.swift", text: """
        content.confirmationDialog("Sure?", isPresented: $p) {
            // dialogTask:exempt 對象由參數帶著 test:someTest
            Button("Revoke") { Task { await model.confirmRevocation(of: device) } }
            Button("Other") { Task { await model.confirmOther() } }
        }
        """)
        let found = Self.findings(in: file)
        #expect(found.count == 2)
        #expect(try found.element(at: 0).exemptTest == "someTest")
        #expect(try found.element(at: 1).exemptTest == nil)
        #expect(Self.violations(in: file).count == 1)
    }
}
