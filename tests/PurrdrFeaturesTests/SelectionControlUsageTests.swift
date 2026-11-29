import Foundation
import Testing

/// 選擇控制(#313,DESIGN.md「選擇控制」):選項一律像「設定」app 的勾選列上下攤開(`.pickerStyle(.inline)`),
/// 不用點開才看得到的下拉、分段，也不把選項切換藏進選單。例外只有數量沒有上限的主機選擇、頁面層級的 Agents／Spaces 切換，與使用者選定的權限模式膠囊長按選單(#306)。
@Suite("選擇控制用法")
struct SelectionControlUsageTests {
    /// 每個檔案可以有幾個不是 `.inline` 的 Picker(例外)。
    static let nonInlinePickerAllowance = [
        // 方案用量的主機選擇、左上角的主機篩選(主機數量沒有上限)。
        "PlanUsageView.swift": 1,
        "TopNavigationView.swift": 1,
    ]
    /// 可以把 Picker 放在選單裡的檔案：主機篩選與主機挑選鈕,以及左上角 Agents／Spaces 切換鈕的長按選單(#391,SpacesListView)。
    static let hostMenuFiles: Set = ["HostPickerViews.swift", "TopNavigationView.swift", "DataUsageView.swift", "SpacesListView.swift"]

    /// 違規:不是 `.inline` 的 Picker 超過登記數量、列前圓圈的選擇列,以及(不在例外檔案的)選單裡放 Picker。
    static func violations(in file: SourceFile) -> [String] {
        var result: [String] = []
        // SwiftUI 的 `Picker(`(整個識別字:`hostPicker(`、`photosPicker(` 不算)。
        let pickers = file.count("Picker(")
        let inline = file.count(".pickerStyle(.inline)")
        let allowed = nonInlinePickerAllowance[file.name, default: 0]
        if pickers - inline > allowed {
            result.append("\(file.name):\(pickers - inline) 個 Picker 不是 .inline(允許 \(allowed) 個)")
        }
        // 手繪的選擇列與卡片一律列尾打勾(同 `.inline` Picker),不用列前的實心／空心圓圈(含 Purrdr Plus 方案卡)。
        for hit in file.matches(#""checkmark.circle.fill" : "circle""#) {
            result.append("\(hit.location) 選擇列用列前圓圈，改成列尾打勾")
        }
        guard !hostMenuFiles.contains(file.name) else { return result }
        for menu in file.all.blocks(after: "Menu") + file.all.blocks(after: ".contextMenu") where menu.contains("Picker(") {
            result.append("\(file.name):\(menu.tokens.first?.line ?? 0) 選單裡有 Picker")
        }
        return result
    }

    @Test("畫面的選項一律攤開成勾選列：只有例外可以用下拉或分段，選單裡只有主機選擇")
    func screensExpandOptions() {
        let files = SourceScan.files(.features)
        #expect(files.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        let violations = files.flatMap(Self.violations(in:))
        #expect(violations.isEmpty, "選項改用 .pickerStyle(.inline) 攤開，不放進選單:\n\(violations.joined(separator: "\n"))")
    }

    @Test("掃描:非 inline 的 Picker、列前圓圈與選單裡的 Picker 抓得到,inline 與主機選單檔案不算")
    func detectionRules() {
        func check(_ name: String, _ text: String) -> Int { Self.violations(in: SourceFile(name: name, text: text)).count }
        #expect(check("A.swift", "Picker(\"x\", selection: $s) { }.pickerStyle(.menu)") == 1)
        #expect(check("A.swift", "Picker(\"x\", selection: $s) { }.pickerStyle(.inline)") == 0)
        #expect(check("A.swift", "let v = ok ? \"checkmark.circle.fill\" : \"circle\"") == 1)
        #expect(check("A.swift", "Menu {\n Picker(\"x\", selection: $s) { }.pickerStyle(.inline)\n}") == 1)
        #expect(check("HostPickerViews.swift", "Menu {\n Picker(\"x\", selection: $s) { }.pickerStyle(.inline)\n}") == 0)
        #expect(check("A.swift", "hostPicker(x)\nlet photosPicker = 1") == 0)
        #expect(check("PlanUsageView.swift", "Picker(\"x\", selection: $s) { }") == 0)
    }
}
