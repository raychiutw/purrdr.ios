import PurrdrCore

/// 主機服務還沒有「新增專案、Bot、Bot 群組」的訊息(purrdr.host#524、#544):一律回報沒有這項能力。
/// 協定同步進來後只要改這個檔案。
extension HTTPSHostConnection: SourceCreating {
    public func creationCatalog() async throws -> CreationCatalog? { nil }

    public func create(_ request: CreationRequest) async throws -> CreationResult {
        throw CreationNotSent(.unsupported("source_creation"))
    }
}
