/// 會改變主機的請求**已經寫出**、卻沒收到回覆:主機可能做了,也可能沒做。
///
/// 只有連線層知道有沒有寫出,由它丟這個型別;沒寫出(撥號失敗、還排在佇列裡就放棄)與主機明確回覆的錯誤照原樣丟。
/// 呼叫端只看型別,不從錯誤種類猜。
public struct HostRequestOutcomeUnknown: Error {
    /// 沒收到回覆的原因(逾時、斷線…),給畫面說明用。
    public let cause: any Error

    public init(cause: any Error) { self.cause = cause }
}

/// 主機回覆了,但說無法證明有沒有做到(其他來源的 `outcome: unproven` 或看不懂的值):可能已經做了。
/// 作為 `HostRequestOutcomeUnknown` 的原因,呼叫端用同一套「結果不明」處理。
public struct HostActionUnproven: Error {
    public init() {}
}

/// 會改變主機的請求**確定沒有寫出**(撥號失敗、握手失敗、還排在佇列裡就放棄):主機什麼都沒做,可以再試。
/// 與 `HostRequestOutcomeUnknown` 成對:要告訴使用者「沒有送出」的操作由連線層丟這個型別。
public struct HostRequestNotSent: Error {
    public let cause: any Error

    public init(cause: any Error) { self.cause = cause }
}
