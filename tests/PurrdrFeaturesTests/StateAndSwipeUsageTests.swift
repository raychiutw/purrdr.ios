import Foundation
import Testing

/// 左滑、空狀態、頁內錯誤、載入中的統一用法(#626、spec #612)。原始碼守門,prior art:`AlertUsageTests`。
/// - 可刪除、可關閉的列有 trailing `.swipeActions`,而且不標 `role: .destructive`(確認前列不該被系統先移走,0.52.1 閃退的教訓)。
/// - 空狀態用系統 `ContentUnavailableView`,載入第一次用骨架、局部動作用 `ProgressView`。
/// - 頁內錯誤用 `ErrorLabel`(紅色三角說明),不自己拼 `Label(…, systemImage: "exclamationmark.triangle")`。
@Suite("左滑、空狀態、錯誤、載入的用法")
struct StateAndSwipeUsageTests {
    // MARK: - 左滑

    @Test("可刪除或可關閉的列都有左滑:通知裝置、登入中的裝置、登入方式、已配對裝置、Tab")
    func removableRowsHaveTrailingSwipe() throws {
        for name in ["PushDevicesSection.swift", "MemberView.swift", "PairedDevicesSection.swift", "WorkspaceActionsViews.swift"] {
            #expect(try SourceScan.file(name).contains(".swipeActions"), "\(name) 沒有 trailing swipe")
        }
        let member = try SourceScan.file("MemberView.swift")
        #expect(member.all.blocks(after: ".swipeActions").count >= 2, "登入中的裝置與登入方式都要有左滑")
        let push = try SourceScan.file("PushDevicesSection.swift")
        #expect(push.contains(#"Button("Turn Off Notifications""#) && push.all.blocks(after: ".swipeActions").count == 1)
    }

    @Test("左滑按鈕不標 destructive role,紅色用 tint(確認前列不該被系統先移走)")
    func swipeButtonsAreNotDestructive() {
        var violations: [String] = []
        var blocks = 0
        for file in SourceScan.files(.features) {
            for block in file.all.blocks(after: ".swipeActions") {
                blocks += 1
                if block.contains("role: .destructive") { violations.append(file.name) }
            }
        }
        #expect(blocks >= 5)
        #expect(violations.isEmpty, "swipeActions 裡不要 role: .destructive:\(violations)")
    }

    @Test("掃描器:辨識 swipeActions 區塊與裡面的 destructive")
    func scannerFindsDestructiveInSwipe() {
        let bad = SourceFile(name: "Bad.swift", text: """
        Row().swipeActions { Button("X", role: .destructive) { go() } }
        Other()
        """).all.blocks(after: ".swipeActions")
        #expect(bad.count == 1 && bad[0].contains("role: .destructive"))
        let good = SourceFile(name: "Good.swift", text: """
        Row().swipeActions(edge: .trailing, allowsFullSwipe: false) { if a { Button("X") { go() }.tint(.red) } }
        .contextMenu { Button("Y", role: .destructive) { go() } }
        """).all.blocks(after: ".swipeActions")
        #expect(good.count == 1 && !good[0].contains("destructive"))
    }

    // MARK: - 空狀態與載入

    @Test("空狀態用系統 ContentUnavailableView:通知裝置、流量沒資料、帳號通知沒有主機、新增聊天沒有 Agent、方案用量說明")
    func emptyStatesUseContentUnavailableView() throws {
        for name in ["PushDevicesSection.swift", "DataUsageView.swift", "AccountEntryViews.swift", "NewChatView.swift", "PlanUsageView.swift"] {
            #expect(try SourceScan.file(name).contains("ContentUnavailableView"), "\(name) 的空狀態不是系統空狀態")
        }
        let push = try SourceScan.file("PushDevicesSection.swift")
        let empty = try #require(push.matches(#".accessibilityIdentifier("account.pushDevices.empty")"#).first)
        #expect(push.all.chainRoot(of: empty) == "ContentUnavailableView", "通知裝置的空狀態識別碼要掛在系統空狀態上")
        let usage = try SourceScan.file("DataUsageView.swift")
        #expect(!usage.contains(#""*Nothing is counted yet*""#), "流量沒資料不再只寫在註腳")
        let planUsage = try SourceScan.file("PlanUsageView.swift")
        let message = try #require(planUsage.declaration("struct", "PlanUsageMessage"))
        #expect(message.contains("ContentUnavailableView"), "PlanUsageMessage 不要自己畫圖示加文字")
    }

    @Test("整頁第一次載入用骨架,不是整頁轉圈:裝置清單、Git 變更")
    func firstLoadUsesSkeleton() throws {
        for name in ["PushDevicesSection.swift", "PairedDevicesSection.swift", "ChangesView.swift"] {
            #expect(try SourceScan.file(name).contains("RowsSkeleton("), "\(name) 第一次載入沒有骨架")
        }
        let member = try SourceScan.file("MemberView.swift")
        #expect(member.contains(#"RowsSkeleton(identifier: "account.signInDevices.loading")"#))
        let paired = try SourceScan.file("PairedDevicesSection.swift")
        #expect(!paired.contains("ProgressView().frame(maxWidth: .infinity)"), "已配對裝置第一次載入不要整頁轉圈")
        let changes = try SourceScan.file("ChangesView.swift")
        #expect(!changes.contains("ProgressView()"), "Git 變更第一次載入不要整頁轉圈")
    }

    // MARK: - 頁內錯誤

    /// 自拼的頁內錯誤:`Label(…, systemImage: "exclamationmark.triangle")`,不在系統空狀態裡、也沒有 `// errorLabel:exempt`。
    static func handMadeErrorLabels(in file: SourceFile) -> [SourceMatch] {
        file.matches("Label(").filter { match in
            guard let close = SourceScanner.closer(of: match.range.upperBound - 1, in: file.tokens) else { return false }
            let call = SourceSlice(file: file.name, tokens: Array(file.tokens[match.range.lowerBound ... close]))
            guard call.contains(#"systemImage: "exclamationmark.triangle""#) else { return false }
            let before = file.tokens[max(0, match.range.lowerBound - 24) ..< match.range.lowerBound]
            if before.contains(where: { $0.text == "ContentUnavailableView" }) { return false }
            return !file.hasComment(containing: "errorLabel:exempt", in: match.line ... match.line + 2)
        }
    }

    @Test("頁內錯誤一律 ErrorLabel,不自己拼紅色三角 Label(系統空狀態裡的與需求提示除外)")
    func inlineErrorsUseErrorLabel() {
        let violations = SourceScan.files(.features).filter { $0.name != "ErrorLabel.swift" }.flatMap(Self.handMadeErrorLabels(in:))
        #expect(violations.isEmpty, "頁內錯誤用 ErrorLabel(需求提示不是錯誤時在該行後 2 行內寫 // errorLabel:exempt 原因):\n\(SourceScan.report(violations))")
    }

    @Test("掃描器:自拼的紅色三角 Label 會被抓到,空狀態裡的與有豁免註記的不算")
    func handMadeErrorLabelScanner() {
        let bad = SourceFile(name: "Bad.swift", text: """
        VStack {
            Label("Oops", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
        }
        """)
        #expect(Self.handMadeErrorLabels(in: bad).count == 1)
        let empty = SourceFile(name: "Empty.swift", text: """
        ContentUnavailableView {
            Label("Oops", systemImage: "exclamationmark.triangle")
        }
        """)
        #expect(Self.handMadeErrorLabels(in: empty).isEmpty)
        let exempt = SourceFile(name: "Exempt.swift", text: """
        Label("Needs update", systemImage: "exclamationmark.triangle")
            // errorLabel:exempt 需求提示
            .font(.footnote)
        """)
        #expect(Self.handMadeErrorLabels(in: exempt).isEmpty)
    }

    @Test("原本自拼的錯誤列已換成 ErrorLabel")
    func formerInlineErrorsAreErrorLabels() throws {
        let expected = [
            "CodexLauncherSection.swift", "PermissionModeSection.swift", "UsageSectionView.swift", "HostPushSection.swift",
            "PlanUsageView.swift", "PushDevicesSection.swift", "HostOverviewView.swift",
        ]
        for name in expected {
            #expect(try SourceScan.file(name).contains("ErrorLabel("), "\(name) 的頁內錯誤不是 ErrorLabel")
        }
    }

    // MARK: - 做完再送

    @Test("做完再送不能用的原因寫在 footer,不再點了跳 alert")
    func sendWhenDoneReasonIsFooter() throws {
        #expect(!(try SourceScan.file("SendWhenDoneViews.swift")).contains(".alert("))
        #expect(try SourceScan.file("ConversationMenuSheets.swift").contains("unavailabilityReason"))
    }
}
