import Foundation

/// 「剛剛」標記(#531):最新轉變成需要你的那一列尾端的文字。
/// 哪一列由 `MergedAgentListModel.justNowTabID` 指出(列表的列與已釘選組都可能有);畫面與 VoiceOver 共用這段文字。
public enum JustNowLabel {
    public static var text: String { String(localized: "Just now") }
}
