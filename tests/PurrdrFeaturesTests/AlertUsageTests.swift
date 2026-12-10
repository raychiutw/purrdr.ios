import Foundation
import Testing

/// alert 與確認對話框的用法(#625、spec #612,HIG Alerts):
/// - 使用者自己發起的刪除、登出、關閉用底部 `confirmationDialog`,不用中央 alert(刪除會員與「仍要登出」除外)。
/// - alert 只在需要使用者決定或擋住流程時用:純告知改頁內說明,所以每個檔案的 `.alert(` 數量有上限,新增要在這裡登記並說明理由。
/// - 有其他動作時取消鈕不叫「OK」。
@Suite("alert 用法")
struct AlertUsageTests {
    /// 每個檔案允許的 `.alert(` 數量(都是需要決定、擋住流程或要輸入文字的);沒列的檔案不允許有 alert。
    static let alertAllowance: [String: Int] = [
        "ExternalEntryAlert.swift": 1,  // 新增主機引導進行中收到外部連結:要不要放棄引導(連結觸發、沒有按鈕可錨定,#1163)
        "PlusView.swift": 1,  // 要先登入、購買失敗等需確認的訂閱結果
        "HostEditorView.swift": 2,  // 主機身分變了、更新 herdr
        "PaneTerminalView.swift": 1,  // 終端機要寫入剪貼簿的同意
        "AccountEntryViews.swift": 3,  // 加入流程的購買失敗、找不到會員、帳號結果通知(後兩者掛在 NavigationStack 外層,#623)
        "HostThemeViews.swift": 1,  // 主機主題同意
        "HostHomeSections.swift": 1,  // 通知帶內容的同意(內容會經後台與 Apple、鎖定畫面可能被看到,#961)
        "HostUsageSection.swift": 1,  // 主機頁用量區就地開啟用量顯示的同意(#743)
        "PushDevicesSection.swift": 1,  // 重新命名(輸入文字)
        "MemberView.swift": 4,  // 訂閱結果、鎖定提示、Plus 已開啟、刪除會員、重新命名
        "WorkspaceActionsViews.swift": 2,  // 重新命名(輸入文字)、關閉失敗
        "CodexLauncherSection.swift": 1,  // Codex 啟動器同意
        "DemoModeViews.swift": 1,  // 開啟與結束 Demo 模式的確認(開啟會收起真實主機,#741)
        "FileOperationsViews.swift": 1,  // 永久刪除的確認(沒有垃圾桶;選單、滑動與多選三個入口共用同一個兩段確認,資料夾先列數量)
        "TextEditorView.swift": 1,  // 另存新檔的檔名(輸入文字)
        "TopNavigationView.swift": 2,  // 結束 Demo 模式的確認(退出膠囊,#741)、刪除主機後公鑰還留在主機上(主機已刪,沒有頁面可放說明;附拷貝清除指令,#869)
        "HostConnectionAdditionAlerts.swift": 2,  // 同一台主機要不要加為連線方式(要使用者決定,#780、#1268)、身分驗證不符被擋下的警告(安全警告、新加的主機已保留成獨立主機,#1268)
    ]

    @Test("每個檔案的 alert 數量不超過登記的上限")
    func alertCountsStayWithinAllowance() {
        let files = SourceScan.files(.features)
        #expect(files.count > 10)
        var violations: [String] = []
        for file in files {
            let count = file.count(".alert(")
            let allowed = Self.alertAllowance[file.name, default: 0]
            if count > allowed { violations.append("\(file.name):\(count) 個 alert(允許 \(allowed))") }
        }
        #expect(violations.isEmpty, "純告知改頁內說明,需要決定的才用 alert:\n\(violations.joined(separator: "\n"))")
    }

    @Test("使用者發起的移除與登出用 confirmationDialog,不用中央 alert")
    func destructiveConfirmationsUseDialog() throws {
        let hosts = try SourceScan.file("SettingsTab.swift")
        #expect(!hosts.contains(".alert("))
        // 移除主機的確認對話框掛在「Remove Host」按鈕上(HostOverviewView,#625)。
        let overview = try SourceScan.file("HostOverviewView.swift")
        #expect(overview.contains(".confirmationDialog("))
        let member = try SourceScan.file("MemberView.swift")
        #expect(!member.contains(#".alert("Sign Out?""#))
        #expect(member.contains(#".confirmationDialog("Sign Out?""#))
        #expect(member.contains(#".alert("Delete Member?""#), "刪除會員後果最嚴重,保留 alert")
    }

    /// 違規:`.confirmationDialog(` 的修飾鏈起頭不是 Button／Menu,上面也沒有 `// confirmationDialog:anchor <原因>`(#625)。
    static func unanchoredDialogs(in file: SourceFile) -> [SourceMatch] {
        file.matches(".confirmationDialog(").filter { match in
            let root = file.all.chainRoot(of: match) ?? ""
            let anchoredToButton = root == "Button" || root.hasPrefix("Menu")
            let attested = file.hasComment(containing: "confirmationDialog:anchor", in: max(1, match.line - 2) ... match.line)
            return !anchoredToButton && !attested
        }
    }

    @Test("確認對話框掛在觸發的 Button／Menu 上,不掛整個畫面(#625,iOS 26 錨定在按鈕)")
    func confirmationDialogsAnchorToTrigger() {
        let files = SourceScan.files(.features)
        let dialogs = files.reduce(0) { $0 + $1.count(".confirmationDialog(") }
        let violations = files.flatMap(Self.unanchoredDialogs(in:))
        #expect(dialogs >= 10, "掃不到確認對話框(掃描規則壞了?)")
        #expect(violations.isEmpty, "確認對話框要掛在觸發的 Button/Menu 上;從滑動或選單觸發的,掛在那一列並在上面寫 // confirmationDialog:anchor 原因:\n\(SourceScan.report(violations))")
    }

    @Test("掃描:掛在整個畫面的確認對話框會被抓到,掛在 Button 或有註記的會過")
    func scannerCatchesScreenLevelDialog() {
        let screen = SourceFile(name: "S.swift", text: """
        var body: some View {
            List {
                Button("Remove") { go() }
            }
            .appGroupedList()
            .confirmationDialog("Sure?", isPresented: $p) {
                Button("Yes") {}
            }
        }
        """)
        #expect(!Self.unanchoredDialogs(in: screen).isEmpty)
        let button = SourceFile(name: "B.swift", text: """
        Button("Remove") { go() }
            .accessibilityIdentifier("x")
            .confirmationDialog("Sure?", isPresented: $p) {
                Button("Yes") {}
            }
        """)
        #expect(Self.unanchoredDialogs(in: button).isEmpty)
        let attested = SourceFile(name: "A.swift", text: """
        Row()
            // confirmationDialog:anchor 由滑動觸發
            .confirmationDialog("Sure?", isPresented: $p) {}
        """)
        #expect(Self.unanchoredDialogs(in: attested).isEmpty)
    }

    @Test("被取代的籠統標題與純告知 alert 已移除")
    func noGenericOrInformationalAlertTitles() {
        let forbidden = [#".alert("Can’t Paste""#, #".alert("Can’t Upload""#, #".alert("Couldn’t Finish""#, ".alert(resultTitle", #".alert("Send When Done""#]
        let violations = SourceScan.find(forbidden, in: SourceScan.files(.features))
        #expect(violations.isEmpty, "\(SourceScan.report(violations))")
    }

    @Test("有其他動作的 alert 取消鈕用「Not Now」,不用「OK」")
    func cancelButtonsAreNotOK() throws {
        let plus = try SourceScan.file("PlusView.swift")
        #expect(plus.contains(#"Button("Not Now", role: .cancel)"#), "要先登入的 alert")
    }
}
