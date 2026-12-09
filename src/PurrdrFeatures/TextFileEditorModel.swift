import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 文字檔編輯器(主機檔案管理 #1140、spec #1131 故事 17~19):UTF-8、1 MiB 以內的純文字等寬編輯。
/// 儲存帶讀取時的版本;版本不符(Agent 同時改了檔案)不覆蓋,讓使用者選「重新載入」(放棄自己的修改)或「另存」(存成別的檔名)。
/// 超過上限或不是 UTF-8 只能下載,並說明原因。版本是不透明字串,只比對相等。
@MainActor
@Observable
public final class TextFileEditorModel: Identifiable {
    public enum Phase: Equatable {
        case loading
        /// 讀到了,可以編輯(唯讀裝置也是這個狀態,但 `canEdit` 為 false)。
        case ready
        /// 超過編輯上限:只能下載。
        case tooLarge
        /// 不是 UTF-8:只能下載。
        case notUTF8
        case failed(DisplayedError)
    }

    /// 版本衝突:`currentVersion` 是主機上現在的版本。
    public struct Conflict: Equatable, Sendable {
        public var currentVersion: String

        public init(currentVersion: String) { self.currentVersion = currentVersion }
    }

    public nonisolated let id = UUID()
    /// 目前編輯的檔案路徑(另存成功後換成新檔)。
    public private(set) var path: String
    public private(set) var phase: Phase = .loading
    /// 編輯中的文字(畫面雙向綁定)。
    public var text = ""
    /// 讀取(或上次儲存)時的版本;儲存時帶回去。
    public private(set) var version: String?
    /// 上次讀到或儲存的內容,用來判斷有沒有沒存的修改。
    private var savedText = ""
    public private(set) var isSaving = false
    public private(set) var conflict: Conflict?
    /// 一次性的提示(儲存失敗、另存失敗)。
    public var notice: DisplayedError?
    /// 剛儲存成功(畫面短暫顯示);下次修改文字時由畫面清掉。
    public private(set) var savedMessage: String?

    private let editor: any HostTextEditing
    private let isReadOnly: @MainActor () -> Bool
    private let knownSize: Int64?
    private let maximumBytes: Int
    private let onSaved: @MainActor () async -> Void
    private var generation = 0

    public init(
        path: String, knownSize: Int64? = nil, editor: any HostTextEditing, isReadOnly: @escaping @MainActor () -> Bool,
        maximumBytes: Int = HostTextLimits.maximumBytes, onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        self.path = path
        self.knownSize = knownSize
        self.editor = editor
        self.isReadOnly = isReadOnly
        self.maximumBytes = maximumBytes
        self.onSaved = onSaved
    }

    public var name: String { HostPathSyntax.lastComponent(path).map(String.init) ?? path }

    /// 可以編輯:讀好了、而且不是唯讀裝置。
    public var canEdit: Bool { phase == .ready && !isReadOnly() }
    public var isReadOnlyDevice: Bool { isReadOnly() }
    public var hasUnsavedChanges: Bool { phase == .ready && text != savedText }
    public var canSave: Bool { canEdit && hasUnsavedChanges && !isSaving && conflict == nil }
    /// 只能下載(超過上限或不是 UTF-8)。
    public var isDownloadOnly: Bool { phase == .tooLarge || phase == .notUTF8 }

    /// 只能下載的原因(白話)。
    public var downloadOnlyReason: String? {
        switch phase {
        case .tooLarge: String(localized: "This file is over 1 MB, so it can only be downloaded.")
        case .notUTF8: String(localized: "This file isn’t plain text, so it can only be downloaded.")
        default: nil
        }
    }

    // MARK: - 讀取

    /// 讀檔(第一次開啟或「重新載入」)。已知大小超過上限時不送請求。
    public func load() async {
        generation += 1
        let generation = generation
        conflict = nil
        savedMessage = nil
        phase = .loading
        if let knownSize, knownSize > maximumBytes {
            phase = .tooLarge
            return
        }
        do {
            let file = try await editor.filesTextRead(path: path)
            guard self.generation == generation else { return }
            text = file.text
            savedText = file.text
            version = file.version
            phase = .ready
        } catch is CancellationError {
            return
        } catch {
            guard self.generation == generation else { return }
            switch error {
            case HostFileManagementError.tooLarge: phase = .tooLarge
            case HostTextError.notUTF8: phase = .notUTF8
            default: phase = .failed(DisplayedError(Self.message(for: error), error: error))
            }
        }
    }

    // MARK: - 儲存

    /// 儲存:帶讀取時的版本。版本不符進入衝突狀態(不覆蓋),其他失敗留著文字、給提示。
    public func save() async {
        guard canSave, let version else { return }
        guard text.utf8.count <= maximumBytes else {
            notice = DisplayedError(Self.message(for: HostFileManagementError.tooLarge), error: HostFileManagementError.tooLarge)
            return
        }
        isSaving = true
        notice = nil
        defer { isSaving = false }
        do {
            let outcome = try await editor.filesTextWrite(path: path, text: text, expectedVersion: version)
            apply(outcome, savedText: text)
            if case .written = outcome { await onSaved() }
        } catch is CancellationError {
            return
        } catch {
            notice = DisplayedError(Self.message(for: error), error: error)
        }
    }

    private func apply(_ outcome: HostTextWriteOutcome, savedText saved: String) {
        switch outcome {
        case .written(let newVersion, _):
            version = newVersion
            savedText = saved
            savedMessage = String(localized: "Saved")
        case .versionMismatch(let currentVersion, _):
            conflict = Conflict(currentVersion: currentVersion)
        }
    }

    // MARK: - 衝突的兩條出路

    /// 重新載入主機上的最新內容,放棄自己沒存的修改(畫面先確認)。
    public func reloadAfterConflict() async {
        await load()
    }

    /// 另存成同資料夾的別的檔名(帶自己的修改,不帶版本 = 新增,不覆蓋任何檔案)。
    /// 成功後編輯器改成編輯新檔;名稱不合法或已有同名項目時留在衝突狀態、給提示。
    public func saveAs(name rawName: String) async {
        guard conflict != nil, !isSaving else { return }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(name), let parent = HostPathSyntax.parent(of: path) else {
            notice = DisplayedError(
                String(localized: "This file name can’t be used."), category: "TextFileEditor", code: "invalidName")
            return
        }
        let target = HostPathSyntax.appending(name, to: parent)
        guard target != path else {
            notice = DisplayedError(
                String(localized: "Choose a different name. A file with this name is already there."), error: HostTextError.alreadyExists)
            return
        }
        guard text.utf8.count <= maximumBytes else {
            notice = DisplayedError(Self.message(for: HostFileManagementError.tooLarge), error: HostFileManagementError.tooLarge)
            return
        }
        isSaving = true
        notice = nil
        defer { isSaving = false }
        do {
            let outcome = try await editor.filesTextWrite(path: target, text: text, expectedVersion: nil)
            guard case .written(let newVersion, _) = outcome else {
                notice = DisplayedError(Self.message(for: HostTextError.alreadyExists), error: HostTextError.alreadyExists)
                return
            }
            path = target
            version = newVersion
            savedText = text
            conflict = nil
            savedMessage = String(localized: "Saved as “\(name)”")
            await onSaved()
        } catch is CancellationError {
            return
        } catch {
            notice = DisplayedError(Self.message(for: error), error: error)
        }
    }

    /// 檔名只能是單一一段:不能空、不能含路徑分隔字元、不能是 `.`／`..`。
    static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        return !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }

    /// 先看看另存的建議檔名:`notes.txt` → `notes (copy).txt`。
    public var suggestedSaveAsName: String {
        let ns = name as NSString
        let ext = ns.pathExtension
        let base = ns.deletingPathExtension
        return ext.isEmpty ? "\(base) (copy)" : "\(base) (copy).\(ext)"
    }

    static func message(for error: any Error) -> String {
        switch error {
        case HostFileManagementError.tooLarge:
            String(localized: "The text is over 1 MB, which is more than Purrdr can save here.")
        case HostTextError.notUTF8:
            String(localized: "This file isn’t plain text, so it can only be downloaded.")
        case HostTextError.alreadyExists:
            String(localized: "Choose a different name. A file with this name is already there.")
        case HostFileManagementError.notFound:
            String(localized: "This file isn’t on the host anymore.")
        case HostFileManagementError.permissionDenied:
            String(localized: "The host doesn’t let Purrdr change this file.")
        case HostFileManagementError.outOfScope:
            String(localized: "This file isn’t in a folder Purrdr can manage.")
        default:
            FolderBrowserModel.message(for: error)
        }
    }
}
