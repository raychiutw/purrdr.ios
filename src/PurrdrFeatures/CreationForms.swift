import PurrdrCore

/// 一台主機上的新增表單。結果不明的那一份在本次 app 執行期間留著:回來時輸入與識別碼都不變,重送不會建立兩份。
@MainActor
public final class CreationForms {
    private var forms: [String: SourceCreationModel] = [:]

    public init() {}

    public func model(
        kind: CreationKind, source: CreationSource, make: () -> SourceCreationModel?
    ) -> SourceCreationModel? {
        let key = source.id + "/" + kind.rawValue
        if let kept = forms[key], kept.isUnresolved {
            kept.update(source)
            return kept
        }
        forms[key] = make()
        return forms[key]
    }
}
