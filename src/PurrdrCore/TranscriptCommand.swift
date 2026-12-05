/// 主機指令建構:SSH 主機一次性 POSIX 腳本的共用外殼(`sh -c '<腳本>' sh <參數…>`,整段 `LC_ALL=C`)。
///
/// 對話紀錄的讀取、定位、追蹤與預覽腳本已刪除(#783:對話紀錄只經主機服務);這裡只剩 slash 探索等仍在用的外殼。
public enum TranscriptCommand {
    static let prefix = HerdrCommand.pathPrefix + " LC_ALL=C sh -c "

    /// 列表預覽的一個請求：key、定位方式、id 或路徑、Claude 的資料夾名。
    package struct PreviewEntry: Sendable, Equatable {
        package var key: String
        package var type: String
        package var value: String
        package var extra: String
        package var knownVersion: PreviewVersion?

        package init(key: String, type: String, value: String, extra: String = "", knownVersion: PreviewVersion? = nil) {
            self.key = key
            self.type = type
            self.value = value
            self.extra = extra
            self.knownVersion = knownVersion
        }

        /// id 或路徑不安全時為 `nil`(不進 shell,R-I12)。
        package init?(_ request: PreviewRequest) {
            let location = request.target.location
            guard location.isSafe else { return nil }
            self.init(
                key: request.key, type: location.locator.name, value: location.reference.value,
                extra: location.locator.usesProjectFolder ? ClaudeTranscript.projectFolder(forCWD: location.cwd) : ""
            )
            knownVersion = request.knownVersion
        }
    }

    /// 列表預覽每個請求最多讀的檔尾 bytes(估算 HTTPS 預覽請求的期限用)。
    package static let previewBytes = 48_000

    package static func command(_ script: String, arguments: [String]) -> String {
        ([prefix + PosixShell.quote(HostScriptTimeLimit.posixRead(script)), "sh"] + arguments.map(PosixShell.quote)).joined(separator: " ")
    }
}
