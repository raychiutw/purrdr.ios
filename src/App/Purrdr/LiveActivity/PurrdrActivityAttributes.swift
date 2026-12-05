import ActivityKit
import PurrdrNotificationContent

/// 即時動態的屬性(#763)。app 與 Widget extension 共用同一份檔案(extension 資料夾裡是指向這裡的符號連結),
/// ActivityKit 依型別名稱對應兩邊。內容只有 `LiveActivityContentState`:沒有標題、workspace 或任何對話內容。
struct PurrdrActivityAttributes: ActivityAttributes {
    typealias ContentState = LiveActivityContentState
}
