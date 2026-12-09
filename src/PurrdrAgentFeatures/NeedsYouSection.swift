import Foundation

/// 「需要你」的文字(#531):最新轉變成需要你的那一列尾端的「剛剛」標記。
/// 獨立的「需要你」段落已移除(#1225):需要你的聊天只在單一列表裡依「需要你優先」排序出現,
/// 「剛剛」由 `MergedAgentListModel.justNowTabID` 指出是哪一列。
public enum NeedsYouSection {
    /// 最新轉變那一列尾端的標記(畫面與 VoiceOver 共用)。
    public static var justNowText: String { String(localized: "Just now") }
}
