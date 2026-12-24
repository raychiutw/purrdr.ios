/// pane id 屬於主機回報過的哪個對話來源(#1604)。來源的 pane id 是「來源 id:…」;只比對主機回報過的 id,
/// 不解析其餘部分、不寫死名稱。核心與 Notification Service Extension 共用,規則只在這裡。
public enum PaneSources {
    public static func owner(of paneID: String, among sourceIDs: some Sequence<String>) -> String? {
        sourceIDs.filter { paneID.hasPrefix($0 + ":") }.max { $0.count < $1.count }
    }
}
