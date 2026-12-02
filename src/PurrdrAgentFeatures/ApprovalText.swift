import Foundation
import PurrdrCore

/// 核准卡上的文字:工具輸入預覽與 Claude 選項的標題(核准卡與之後的提問卡共用的純邏輯)。
public enum ApprovalText {
    /// 要批准的內容:常見欄位(指令、路徑、網址)的值;沒有就是原始 JSON。
    public static func inputPreview(_ toolInputJSON: String) -> String { "" }

    /// Claude 選項的標題,例如「永遠允許 Bash(cargo test:*)」。
    public static func optionTitle(_ option: HostServiceProtocol.PermissionOption) -> String { "" }
}
