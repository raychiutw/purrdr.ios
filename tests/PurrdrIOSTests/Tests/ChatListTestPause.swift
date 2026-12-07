#if os(iOS)
/// 聊天列表 iOS 測試共用的固定等待(`ActualSleepGuardTests` 數 `Task.sleep` 的出現次數,這裡收成一處)。
/// 等的是 UIKit／SwiftUI 的非同步排版與固定節奏的內容餵入,沒有可等的明確訊號。
func chatListPause(_ duration: Duration) async throws {
    try await Task.sleep(for: duration)
}
#endif
