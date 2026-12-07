import Foundation
import PurrdrCore

/// 主機設定項(Claude hook、Antigravity 手機核准、Codex 標題;#1020)共用的動作狀態:
/// 等使用者確認的動作、處理中、改設定失敗的說明。各 model 持有一份、把欄位轉發成自己的公開屬性。
///
/// 規則集中在這裡:
/// - 確認只能由 `request` 建立(呼叫端先判斷能不能做),`cancel` 收掉。
/// - `accept` **同步**把確認收掉才回傳「該跑的動作」(#1002):對話框的按鈕動作之後系統才把 `isPresented` 設回 false
///   (會呼叫 `cancel`),動作若丟進 `Task` 才檢查確認,就會因為確認已被收掉而什麼都不送。
/// - `begin` 進入處理中並清掉上次的失敗說明;結束時 `finish`。
package struct HostSettingActionState<Confirmation: Equatable & Sendable>: Sendable {
    package private(set) var confirmation: Confirmation?
    package private(set) var isWorking = false
    package private(set) var actionError: DisplayedError?

    package init() {}

    package mutating func request(_ action: Confirmation) {
        confirmation = action
    }

    /// 同意:確認正好是 `action` 才收掉並回 `true`(呼叫端接著開始送出);否則什麼都不動、回 `false`。
    package mutating func accept(_ action: Confirmation) -> Bool {
        guard confirmation == action else { return false }
        confirmation = nil
        return true
    }

    package mutating func cancel() {
        confirmation = nil
    }

    package mutating func begin() {
        isWorking = true
        actionError = nil
    }

    package mutating func finish() {
        isWorking = false
    }

    package mutating func fail(_ error: DisplayedError) {
        actionError = error
    }
}

/// 在期限內等結果;到期丟 `HostCommandError.deadlineExceeded`、不等卡住的請求配合取消。
/// 讀狀態(含先問唯讀)、開啟、關閉／還原各自套同一個期限。
package struct HostSettingRequest<Connection: Sendable>: Sendable {
    private let connection: Connection
    private let sleep: Sleep

    package init(connection: Connection, sleep: @escaping Sleep) {
        self.connection = connection
        self.sleep = sleep
    }

    package func bounded<Value: Sendable>(
        deadline: Duration = HostCommandDeadline.standard,
        _ operation: @escaping @Sendable (Connection) async throws -> Value
    ) async throws -> Value {
        let connection = connection
        return try await HostCommandDeadline.run(deadline, sleep: sleep) { try await operation(connection) }
    }
}
