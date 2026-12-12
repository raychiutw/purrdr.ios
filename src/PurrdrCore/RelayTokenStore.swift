import Foundation
import Synchronization

/// Cloudflare API 權杖存放處。**以 Cloudflare 帳號 ID 區分**(一支手機可存多把),與會員無關(purrdr.ios#1329)。
/// iOS 的實作是 Keychain(`PurrdrFeatures.KeychainRelayTokenStore`,只在這支裝置、不進 iCloud)。
public protocol RelayTokenStore: Sendable {
    func token(accountID: String) throws -> String?
    /// `nil` 表示刪除。
    func setToken(_ token: String?, accountID: String) throws
}

extension RelayTokenStore {
    /// 讀得到的權杖;讀取失敗與空字串都當沒有。
    public func storedToken(accountID: String) -> String? {
        guard let token = try? token(accountID: accountID), !token.isEmpty else { return nil }
        return token
    }
}

/// 只存在記憶體的權杖存放:測試使用(不碰 Keychain)。
public final class InMemoryRelayTokenStore: RelayTokenStore {
    private let tokens = Mutex<[String: String]>([:])

    public init() {}

    public func token(accountID: String) throws -> String? {
        tokens.withLock { $0[accountID] }
    }

    public func setToken(_ token: String?, accountID: String) throws {
        tokens.withLock { $0[accountID] = token }
    }
}
