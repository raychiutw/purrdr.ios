import Foundation
import PurrdrCore

/// 主機設定項(Claude hook;#1020)共用的動作狀態:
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

/// 讀取序號(#1065):下拉重新整理與頁面出現的補讀可能並發,只有最後開始的那一次可以寫回狀態,較早開始、較晚回來的結果丟棄。
package struct HostSettingRefreshSequence: Sendable {
    private var latest = 0

    package init() {}

    /// 開始一次讀取,回傳它的號碼。
    package mutating func begin() -> Int {
        latest += 1
        return latest
    }

    /// 這次讀取是不是最後開始的那一次。
    package func isCurrent(_ ticket: Int) -> Bool { ticket == latest }
}

/// 設定項共用的唯讀判斷(#1065):讀不到唯讀與否時先當可寫,真的送出時由主機回 `readOnlyDevice` 再切成唯讀。
/// 連線真的有問題時,同一次讀取的狀態請求也會失敗,畫面照樣顯示說明與「再試一次」。
package func readOnlyOrWritable(_ connection: some HostConnection) async -> Bool {
    (try? await connection.isReadOnlyDevice()) ?? false
}
