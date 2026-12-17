import Foundation
import Testing

/// 畫面最上層只有一個呈現出口(#1444、spec #1433):app 主動跳出的提示一律送出打斷,由 `.interruptionOutlet` 呈現;
/// 最上層(`TopNavigationView.swift`,含 `RootTabs`)與掛在最上層的 modifier 不得自己掛 sheet、alert、全螢幕或確認對話框。
/// 使用者自己叫出的確認(例如結束 Demo 模式)在那行上方寫 `// rootPresentation:exempt <原因> test:<測試函式名>`,該測試要存在。
@Suite("最上層唯一呈現出口")
struct RootPresentationOutletTests {
    static let presentations = [".sheet(", ".alert(", ".fullScreenCover(", ".confirmationDialog(", ".popover("]

    /// 掛在最上層、由 `TopNavigationView` 套用的 modifier 所在檔案:它們也不能自己呈現。
    static let rootModifierFiles = ["TailscaleCheckView.swift", "CrashNoticeBanner.swift", "RootPromptInterruptions.swift"]

    struct Finding { var match: SourceMatch; var exemptTest: String? }

    static func findings(in file: SourceFile) -> [Finding] {
        SourceScan.find(presentations, in: [file]).map { match in
            let exempt = file.comments.first { $0.text.contains("rootPresentation:exempt") && ((match.line - 2) ... match.line).contains($0.line) }
            let test = exempt.flatMap { comment in
                comment.text.range(of: "test:").map { String(comment.text[$0.upperBound...]).trimmingCharacters(in: .whitespaces) }
            }
            return Finding(match: match, exemptTest: exempt == nil ? nil : (test ?? ""))
        }
    }

    @Test("整個功能模組只有一個打斷出口,掛在 TopNavigationView")
    func singleOutlet() {
        let files = SourceScan.files(.features)
        #expect(files.count > 10)
        let outlets = SourceScan.find([".interruptionOutlet("], in: files)
        #expect(outlets.map(\.file) == ["TopNavigationView.swift"], "出口應只有一個:\n\(SourceScan.report(outlets))")
    }

    @Test("最上層不自己呈現:沒有登記豁免的 sheet、alert、全螢幕、確認對話框")
    func rootHasNoOtherPresentation() throws {
        let root = try SourceScan.file("TopNavigationView.swift")
        let violations = Self.findings(in: root).filter { $0.exemptTest == nil }.map(\.match)
        #expect(violations.isEmpty, "app 主動跳出的提示改送出打斷(InterruptionCenter):\n\(SourceScan.report(violations))")
    }

    @Test("掛在最上層的 modifier 也不自己呈現")
    func rootModifiersDoNotPresent() throws {
        for name in Self.rootModifierFiles {
            let file = try SourceScan.file(name)
            let found = Self.findings(in: file).map(\.match)
            #expect(found.isEmpty, "\(name) 掛在最上層,不能自己呈現:\n\(SourceScan.report(found))")
        }
        let approvals = try #require(try SourceScan.file("DeviceApprovalViews.swift").declaration("struct", "DeviceApprovalInterruptions"))
        #expect(Self.presentations.allSatisfy { !approvals.contains($0) }, "核准提示只送出打斷,不自己呈現")
    }

    @Test("豁免註記指定的測試存在")
    func exemptionsNameExistingTests() throws {
        let root = try SourceScan.file("TopNavigationView.swift")
        let tests = SourceScan.files(.featuresTests) + SourceScan.files(.uiTests)
        for finding in Self.findings(in: root) {
            guard let name = finding.exemptTest else { continue }
            #expect(!name.isEmpty, "\(finding.match.location) 的豁免沒寫 test:")
            #expect(tests.contains { $0.contains("func \(name)(") }, "\(finding.match.location) 的豁免測試 \(name) 不存在")
        }
    }

    @Test("各自掛在最上層的舊提示已移除")
    func legacyRootPromptsAreGone() {
        let files = SourceScan.files(.features)
        let legacy = SourceScan.find(["hostConnectionAdditionAlerts(", "sheet(item: $navigation.sheet", "leftBehindPrompt"], in: files)
        #expect(legacy.isEmpty, "\(SourceScan.report(legacy))")
    }
}
