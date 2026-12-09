import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 文字檔編輯(#1140、spec #1131 故事 17~19):儲存帶版本、版本衝突選重新載入或另存、超過上限與非 UTF-8 只能下載、唯讀裝置不能編輯。
@MainActor
@Suite("文字檔編輯")
struct TextFileEditorModelTests {
    static let path = "/Users/demo/notes.txt"

    static func model(
        _ editor: FakeHostTextEditing, size: Int64? = nil, readOnly: Bool = false, maximumBytes: Int = HostTextLimits.maximumBytes,
        onSaved: @escaping @MainActor () async -> Void = {}
    ) -> TextFileEditorModel {
        TextFileEditorModel(
            path: path, knownSize: size, editor: editor, isReadOnly: { readOnly }, maximumBytes: maximumBytes, onSaved: onSaved)
    }

    @Test("開啟:讀文字與版本;沒改動不能儲存")
    func loads() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello"])
        let model = Self.model(editor)

        await model.load()

        #expect(model.phase == .ready)
        #expect(model.text == "hello")
        #expect(model.canEdit)
        #expect(!model.hasUnsavedChanges)
        #expect(!model.canSave)
    }

    @Test("儲存:帶讀取時的版本,成功後版本更新、通知檔案頁")
    func savesWithVersion() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello"])
        var saved = 0
        let model = Self.model(editor, onSaved: { saved += 1 })
        await model.load()

        model.text = "hello world"
        #expect(model.canSave)
        await model.save()

        #expect(editor.writeCalls == [.init(path: Self.path, text: "hello world", expectedVersion: "v1")])
        #expect(editor.text(at: Self.path) == "hello world")
        #expect(!model.hasUnsavedChanges)
        #expect(model.conflict == nil)
        #expect(saved == 1)

        model.text = "again"
        await model.save()
        #expect(editor.writeCalls.last?.expectedVersion == "v2", "第二次儲存帶上次儲存後的新版本")
    }

    @Test("版本衝突:不覆蓋、保留自己的修改、進入衝突狀態")
    func conflictKeepsEdits() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello"])
        var saved = 0
        let model = Self.model(editor, onSaved: { saved += 1 })
        await model.load()
        editor.externallyChange(Self.path, to: "agent edit")

        model.text = "my edit"
        await model.save()

        #expect(model.conflict == .init(currentVersion: "v2"))
        #expect(model.text == "my edit")
        #expect(editor.text(at: Self.path) == "agent edit")
        #expect(model.hasUnsavedChanges)
        #expect(!model.canSave, "衝突解決前不能再按儲存")
        #expect(model.notice == nil)
        #expect(saved == 0)
    }

    @Test("衝突選重新載入:換成主機上的最新內容與版本,放棄自己的修改")
    func conflictReload() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello"])
        let model = Self.model(editor)
        await model.load()
        editor.externallyChange(Self.path, to: "agent edit")
        model.text = "my edit"
        await model.save()

        await model.reloadAfterConflict()

        #expect(model.conflict == nil)
        #expect(model.text == "agent edit")
        #expect(!model.hasUnsavedChanges)
        model.text = "agent edit + mine"
        await model.save()
        #expect(editor.writeCalls.last?.expectedVersion == "v2")
        #expect(editor.text(at: Self.path) == "agent edit + mine")
    }

    @Test("衝突選另存:不帶版本寫成同資料夾的新檔,原檔不動,之後編輯的是新檔")
    func conflictSaveAs() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello"])
        var saved = 0
        let model = Self.model(editor, onSaved: { saved += 1 })
        await model.load()
        editor.externallyChange(Self.path, to: "agent edit")
        model.text = "my edit"
        await model.save()

        await model.saveAs(name: "notes (mine).txt")

        #expect(editor.writeCalls.last == .init(path: "/Users/demo/notes (mine).txt", text: "my edit", expectedVersion: nil))
        #expect(editor.text(at: Self.path) == "agent edit")
        #expect(editor.text(at: "/Users/demo/notes (mine).txt") == "my edit")
        #expect(model.path == "/Users/demo/notes (mine).txt")
        #expect(model.conflict == nil)
        #expect(!model.hasUnsavedChanges)
        #expect(saved == 1)
    }

    @Test("另存:已有同名檔案不覆蓋、留在衝突狀態並提示;名稱不合法不送請求")
    func saveAsRejectsExistingAndInvalidNames() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello", "/Users/demo/other.txt": "x"])
        let model = Self.model(editor)
        await model.load()
        editor.externallyChange(Self.path, to: "agent edit")
        model.text = "my edit"
        await model.save()
        let writes = editor.writeCalls.count

        await model.saveAs(name: "other.txt")
        #expect(model.conflict != nil)
        #expect(model.notice != nil)
        #expect(editor.text(at: "/Users/demo/other.txt") == "x")

        model.notice = nil
        for name in ["", "  ", "..", "a/b", "notes.txt"] {
            await model.saveAs(name: name)
            #expect(model.notice != nil, "「\(name)」不能用")
            model.notice = nil
        }
        #expect(editor.writeCalls.count == writes + 1, "只有同名那次送出請求")
    }

    @Test("建議的另存檔名:在副檔名前加 (copy)")
    func suggestedName() {
        let model = Self.model(FakeHostTextEditing())
        #expect(model.suggestedSaveAsName == "notes (copy).txt")
    }

    @Test("超過上限:已知大小超過就不送請求;主機回 files_too_large 也一樣;只能下載並說明")
    func tooLarge() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello"])
        let model = Self.model(editor, size: Int64(HostTextLimits.maximumBytes) + 1)
        await model.load()
        #expect(model.phase == .tooLarge)
        #expect(model.isDownloadOnly)
        #expect(model.downloadOnlyReason != nil)
        #expect(!model.canEdit)
        #expect(editor.readCalls.isEmpty)

        let big = FakeHostTextEditing(files: [Self.path: String(repeating: "a", count: HostTextLimits.maximumBytes + 1)])
        let unknownSize = Self.model(big)
        await unknownSize.load()
        #expect(unknownSize.phase == .tooLarge)
        #expect(big.readCalls == [Self.path])
    }

    @Test("剛好上限可以編輯;編輯後超過上限不送出、提示")
    func boundary() async {
        let editor = FakeHostTextEditing(files: [Self.path: "abc"])
        let model = Self.model(editor, maximumBytes: 4)
        await model.load()
        model.text = "abcde"

        await model.save()

        #expect(model.notice != nil)
        #expect(editor.writeCalls.isEmpty)
    }

    @Test("非 UTF-8:只能下載並說明")
    func notUTF8() async {
        let editor = FakeHostTextEditing()
        editor.putBinary(Data([0xFF, 0xFE, 0x00, 0x80]), at: Self.path)
        let model = Self.model(editor)

        await model.load()

        #expect(model.phase == .notUTF8)
        #expect(model.isDownloadOnly)
        #expect(model.downloadOnlyReason != nil)
        #expect(!model.canEdit)
    }

    @Test("唯讀裝置:讀得到內容但不能編輯與儲存")
    func readOnlyDevice() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello"])
        let model = Self.model(editor, readOnly: true)

        await model.load()
        model.text = "changed"
        await model.save()

        #expect(model.phase == .ready)
        #expect(model.isReadOnlyDevice)
        #expect(!model.canEdit)
        #expect(!model.canSave)
        #expect(editor.writeCalls.isEmpty)
    }

    @Test("讀取失敗:顯示錯誤,可以再試")
    func readFailureRetry() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello"])
        editor.failReads(with: HostFileManagementError.permissionDenied)
        let model = Self.model(editor)

        await model.load()
        guard case .failed = model.phase else { Issue.record("應該是失敗狀態"); return }

        editor.failReads(with: nil)
        await model.load()
        #expect(model.phase == .ready)
    }

    @Test("儲存失敗:留著文字、給提示,不進入衝突")
    func writeFailureKeepsText() async {
        let editor = FakeHostTextEditing(files: [Self.path: "hello"])
        let model = Self.model(editor)
        await model.load()
        editor.failWrites(with: HostFileManagementError.permissionDenied)
        model.text = "edited"

        await model.save()

        #expect(model.notice != nil)
        #expect(model.conflict == nil)
        #expect(model.text == "edited")
        #expect(model.hasUnsavedChanges)
    }

    @Test("協調器:一般檔案才有編輯,唯讀裝置不提供;同時只開一個")
    func coordinator() {
        let editor = FakeHostTextEditing()
        let file = FolderEntry(name: "a.txt", kind: .file, size: 1)
        let folder = FolderEntry(name: "d", kind: .folder, size: 0)
        let writable = TextEditingCoordinator(editor: editor, isReadOnly: { false })
        let readOnly = TextEditingCoordinator(editor: editor, isReadOnly: { true })

        #expect(writable.offersEdit(file))
        #expect(!writable.offersEdit(folder))
        #expect(!readOnly.offersEdit(file))

        writable.edit(path: Self.path, size: 1, download: {}, onSaved: {})
        let first = writable.editing
        writable.edit(path: "/other", size: 1, download: {}, onSaved: {})
        #expect(writable.editing?.id == first?.id)
    }

    @Test("協調器:編輯上限優先用主機回報的,沒讀到才退回常數")
    func coordinatorUsesHostReportedLimit() {
        let editor = FakeHostTextEditing()
        final class Reported: @unchecked Sendable { var value: Int? }
        let reported = Reported()
        let coordinator = TextEditingCoordinator(editor: editor, isReadOnly: { false }, hostTextMaximumBytes: { reported.value })

        #expect(coordinator.maximumBytes == HostTextLimits.maximumBytes)
        reported.value = 2048
        #expect(coordinator.maximumBytes == 2048)
    }
}
