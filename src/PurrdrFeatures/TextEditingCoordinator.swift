import Foundation
import Observation
import PurrdrCore

/// 檔案頁與文字檔編輯器的接線(#1140):由檔案頁的 model 持有,決定哪些檔案可以編輯、開出編輯器。
/// 獨立成一個物件,其他票改檔案頁 model 時不必碰這裡。唯讀裝置不提供編輯。
@MainActor
@Observable
public final class TextEditingCoordinator {
    /// 開著的編輯器(畫面綁 sheet;關閉時設回 `nil`)。
    public var editing: TextFileEditorModel?

    /// 只能下載時的「Download」動作(開編輯器時帶進來)。
    public private(set) var download: (@MainActor () -> Void)?

    private let editor: any HostTextEditing
    private let isReadOnly: @MainActor () -> Bool
    private let hostTextMaximumBytes: @MainActor () -> Int?

    /// - Parameter hostTextMaximumBytes: 主機回報的文字檔上限(`files.roots` 的 `limits.textMaximumBytes`);還沒讀到回 `nil`,退回常數 `HostTextLimits.maximumBytes`。
    public init(
        editor: any HostTextEditing, isReadOnly: @escaping @MainActor () -> Bool,
        hostTextMaximumBytes: @escaping @MainActor () -> Int? = { nil }
    ) {
        self.editor = editor
        self.isReadOnly = isReadOnly
        self.hostTextMaximumBytes = hostTextMaximumBytes
    }

    /// 編輯上限:優先用主機回報的,沒讀到才用常數。
    public var maximumBytes: Int { hostTextMaximumBytes() ?? HostTextLimits.maximumBytes }

    /// 這一列提供「編輯」:一般檔案、而且不是唯讀裝置。超過上限的也提供,打開後說明只能下載。
    public func offersEdit(_ entry: FolderEntry) -> Bool { entry.kind == .file && !isReadOnly() }

    /// 打開編輯器。`onSaved` 在儲存成功後呼叫(檔案頁重新整理列表)。
    public func edit(
        path: String, size: Int64?, download: @escaping @MainActor () -> Void, onSaved: @escaping @MainActor () async -> Void
    ) {
        guard editing == nil else { return }
        self.download = download
        editing = TextFileEditorModel(path: path, knownSize: size, editor: editor, isReadOnly: isReadOnly, maximumBytes: maximumBytes, onSaved: onSaved)
    }
}
