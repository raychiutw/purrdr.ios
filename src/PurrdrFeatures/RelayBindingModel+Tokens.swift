import Foundation
import PurrdrCore

/// 這支手機的 Cloudflare 權杖:讀取、登出清除,與別支手機解綁後的清理。
extension RelayBindingModel {
    /// 登出時刪掉該會員在這支手機的權杖。
    public func forgetToken(memberID: String) {
        try? tokens.setToken(nil, memberID: memberID)
        if self.memberID == memberID { hasStoredToken = false }
    }

    /// 提示已讀:收起「別支手機已解綁」的訊息。
    public func dismissUnboundElsewhere() { unboundElsewhere = false }

    func refreshStoredTokenFlag(memberID: String) {
        hasStoredToken = tokens.storedToken(memberID: memberID) != nil
    }

    /// 輸入框的權杖優先,沒有才用已存的。
    func currentToken(memberID: String) -> String? {
        trimmedInput.isEmpty ? tokens.storedToken(memberID: memberID) : trimmedInput
    }

    /// 有權杖就一定綁定過:後台沒有綁定,表示別支手機解綁了,刪掉這支的權杖並提示。
    func discardTokenAfterUnboundElsewhere(memberID: String) {
        try? tokens.setToken(nil, memberID: memberID)
        hasStoredToken = false
        unboundElsewhere = true
    }
}
