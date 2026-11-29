import Foundation
import Testing

/// modal 的工具列規則(#613、spec #612):關閉一律左上 X(`SheetCloseToolbar`),右上關閉的元件不存在;
/// 有確認動作的 modal 右上是唯一的 ✓(`ModalConfirmToolbar`)。
@Suite("Modal 工具列用法")
struct ModalToolbarUsageTests {
    private static func sources() -> [SourceFile] {
        let files = SourceScan.files(.features)
        #expect(files.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        return files
    }

    @Test("沒有右上關閉的元件，也沒有 role: .close 的按鈕")
    func noTrailingClose() {
        let violations = SourceScan.find(["*TrailingCloseToolbar*", "role: .close"], in: Self.sources())
        #expect(violations.isEmpty, "關閉一律用左上的 SheetCloseToolbar:\n\(SourceScan.report(violations))")
    }

    @Test("有確認動作的 modal 右上用 ModalConfirmToolbar")
    func confirmModalsUseSharedToolbar() throws {
        let required = ["HostTrustView.swift", "ChangesView.swift", "WorkspaceActionsViews.swift", "MemberView.swift", "HostEditorView.swift"]
        for name in required {
            #expect(try SourceScan.file(name).contains("ModalConfirmToolbar"), "\(name) 的確認動作要用 ModalConfirmToolbar")
        }
    }

    @Test("信任主機、行評論、新增 worktree 不再自己放文字的 Cancel 與確認鈕")
    func noHandMadeConfirmation() throws {
        for name in ["HostTrustView.swift", "ChangesView.swift", "WorkspaceActionsViews.swift", "HostEditorView.swift"] {
            #expect(!(try SourceScan.file(name)).contains("ToolbarItem(placement: .confirmationAction)"), "\(name) 不自己放 confirmationAction")
        }
    }
}
