import Foundation
import PurrdrCore

/// 聊天通道頁面的解碼(#498):JSON 解析是純計算，放在背景(`@concurrent`)做，
/// 大量內容不卡畫面。結果回主執行緒交給對話時間軸增量套用(#480:不再整份重建列表)。
enum TranscriptProcessing {
    /// 解碼聊天通道頁面的訊息(JSON 解析放背景);不去重,由呼叫端依 id 合併。`probe` 是測試用的背景計算標記。
    @concurrent
    static func decodeChannelPage(_ page: HostServiceProtocol.ConversationPage, probe: (@Sendable () -> Void)?) async -> [TranscriptMessage] {
        probe?()
        return ConversationPageDecoding.messages(in: page)
    }
}

/// 套用對話紀錄的先進先出鎖(#498):解析在背景做，等待期間主執行緒可以重入，
/// 多段內容(追蹤推送、往上翻、重讀視窗)仍照到達順序套用。
///
/// 與聊天列表的 `ChatListApplyGate`(UIKit 列表要不要延後套用內容的純判斷)是不同的東西。
/// 注意:`body` 裡**不可以再進同一把 gate**(不可重入,會永遠等不到自己);排隊等待時**不理會取消**
/// (等到輪到才執行 `body`,取消要由 `body` 自己檢查)。
@MainActor
final class TranscriptSerialGate {
    private var isHeld = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run(_ body: () async -> Void) async {
        if isHeld {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            isHeld = true
        }
        await body()
        if waiters.isEmpty {
            isHeld = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
