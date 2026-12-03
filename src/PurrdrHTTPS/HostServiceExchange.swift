import Foundation
import PurrdrCore

extension HTTPSHostConnection {
    /// 沒有 `welcome.features` 旗標、較舊的主機服務不認得訊息時(回 `invalid_message`)才加進來的訊息(#783)用:
    /// 送出、等回應(標準期限);錯誤依碼對應,舊主機不認得的訊息是 `HostServiceError.unsupported(feature)`,不退回 SSH。
    func exchange(
        feature: String, _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await withDeadline(HostCommandDeadline.standard) { try await self.sendKeepingErrors(make) }
        if case .errorMessage(let message) = reply {
            if message.code == .invalidMessage { throw HostServiceError.unsupported(feature) }
            throw HTTPSHostConnection.error(for: message)
        }
        return reply
    }
}
