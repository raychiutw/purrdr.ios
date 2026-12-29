import PurrdrCore

/// 主機服務還沒有「新增專案、Bot、Bot 群組」的訊息(purrdr.host#524、#544):一律回報沒有這項能力。
/// 協定定義好之後要做:同步協定(`scripts/sync-purrdr-host.sh`)、加能力旗標(`HostServiceFeature`,沒宣告仍回 `nil`)、
/// 對應訊息與錯誤碼(確定沒送出丟 `CreationNotSent`,送出後沒回覆回 `.unknown`),Demo 的演出改走
/// `DemoHostServiceTransport`,拿掉 `DemoSourceCreator` 的另一條路。
extension HTTPSHostConnection: SourceCreating {
    public func creationCatalog() async throws -> CreationCatalog? { nil }

    public func create(_ request: CreationRequest) async throws -> CreationResult {
        throw CreationNotSent(.unsupported("source_creation"))
    }
}
