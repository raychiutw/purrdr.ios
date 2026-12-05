import Foundation
import Testing

@testable import PurrdrFeatures

/// 主機名稱編輯頁(#855):返回或按 return 儲存,空白名稱退回原名並說明。
@MainActor
@Suite("主機名稱編輯")
struct HostNameEditModelTests {
    struct RenameFailure: Error {}

    @Test("改了名稱,commit 會呼叫 rename 並帶去掉前後空白的新名稱")
    func commitRenamesWithTrimmedName() {
        let model = HostNameEditModel(name: "Studio Mac")
        model.name = "  Build Box \n"
        var renamedTo: [String] = []
        let saved = model.commit { renamedTo.append($0) }
        #expect(saved)
        #expect(renamedTo == ["Build Box"])
        #expect(model.name == "Build Box")
        #expect(model.problem == nil)
    }

    @Test("名稱沒變就不呼叫 rename")
    func unchangedNameDoesNotRename() {
        let model = HostNameEditModel(name: "Studio Mac")
        model.name = "Studio Mac "
        var calls = 0
        let saved = model.commit { _ in calls += 1 }
        #expect(saved)
        #expect(calls == 0)
    }

    @Test("儲存過一次後,再 commit 同樣的名稱不重複儲存")
    func secondCommitIsNoOp() {
        let model = HostNameEditModel(name: "Studio Mac")
        model.name = "Build Box"
        var calls = 0
        _ = model.commit { _ in calls += 1 }
        _ = model.commit { _ in calls += 1 }
        #expect(calls == 1)
    }

    @Test("空白名稱:退回原名、說明原因、回報沒存成")
    func blankNameRevertsWithProblem() {
        let model = HostNameEditModel(name: "Studio Mac")
        model.name = "   "
        let saved = model.commit { _ in throw RenameFailure() }
        #expect(!saved)
        #expect(model.name == "Studio Mac")
        #expect(model.problem == String(localized: "A host needs a name."))
    }

    @Test("空白名稱不會呼叫 rename")
    func blankNameDoesNotCallRename() {
        let model = HostNameEditModel(name: "Studio Mac")
        model.name = ""
        var calls = 0
        _ = model.commit { _ in calls += 1 }
        #expect(calls == 0)
    }

    @Test("儲存失敗後改回有效名稱,說明會清掉")
    func problemClearsAfterValidCommit() {
        let model = HostNameEditModel(name: "Studio Mac")
        model.name = ""
        _ = model.commit { _ in }
        #expect(model.problem != nil)
        model.name = "Build Box"
        let saved = model.commit { _ in }
        #expect(saved)
        #expect(model.problem == nil)
    }

    @Test("非空白名稱 rename 失敗:顯示錯誤本身的說明,不是「需要名稱」")
    func renameFailureShowsOwnDescription() {
        struct Described: LocalizedError { var errorDescription: String? { "Disk is full." } }
        let model = HostNameEditModel(name: "Studio Mac")
        model.name = "Build Box"
        let saved = model.commit { _ in throw Described() }
        #expect(!saved)
        #expect(model.name == "Studio Mac")
        #expect(model.problem == "Disk is full.")
    }
}
