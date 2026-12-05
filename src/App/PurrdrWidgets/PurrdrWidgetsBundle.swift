import SwiftUI
import WidgetKit

/// Purrdr 的桌面小工具與即時動態(#763)。只連結 `PurrdrNotificationContent`(無依賴,extension 記憶體有限);
/// 內容一律沒有對話內容與標題,只有 Agent 種類、狀態與電腦名稱。
@main
struct PurrdrWidgetsBundle: WidgetBundle {
    var body: some Widget {
        AgentStatusWidget()
        AgentLiveActivity()
    }
}
