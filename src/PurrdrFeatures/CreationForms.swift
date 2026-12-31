import PurrdrCore

/// 一台主機上的新增表單,由 `HostsModel` 依主機保存(成員重建仍在)。結果不明的那一份在本次 app 執行期間留著:回來時輸入與識別碼都不變,重送不會建立兩份。
@MainActor
public final class CreationForms {
    private var forms: [String: SourceCreationModel] = [:]

    public init() {}

    /// 使用者按了「捨棄」:內容連同結果不明的請求一起丟掉。
    public func discard(_ model: SourceCreationModel) {
        model.discard()
        forms = forms.filter { $0.value !== model }
    }

    /// 結果不明或結果還沒看過、要原樣回來的那一份。
    func kept(_ kind: CreationKind) -> SourceCreationModel? {
        forms.sorted { $0.key < $1.key }.map(\.value).first { $0.kind == kind && ($0.mayAlreadyBeCreated || $0.holdsNotice) }
    }

    public func model(
        kind: CreationKind, source: CreationSource, make: () -> SourceCreationModel?
    ) -> SourceCreationModel? {
        let key = source.id + "/" + kind.rawValue
        if let kept = forms[key], kept.mayAlreadyBeCreated || kept.holdsNotice {
            kept.update(source)
            return kept
        }
        forms[key] = make()
        return forms[key]
    }
}
