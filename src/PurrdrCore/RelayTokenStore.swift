import Foundation
import Synchronization

/// 會員的 Cloudflare API 權杖存放處。**以會員 ID 區分**:換登入其他會員時讀不到前一位的權杖。
/// iOS 的實作是 Keychain(`PurrdrFeatures.KeychainRelayTokenStore`,只在這支裝置、不進 iCloud、不送後台)。
public protocol RelayTokenStore: Sendable {
    func token(memberID: String) throws -> String?
    /// `nil` 表示刪除。
    func setToken(_ token: String?, memberID: String) throws
}

extension RelayTokenStore {
    /// 讀得到的權杖;讀取失敗與空字串都當沒有。
    public func storedToken(memberID: String) -> String? {
        guard let token = try? token(memberID: memberID), !token.isEmpty else { return nil }
        return token
    }
}

/// 只存在記憶體的權杖存放:測試使用(不碰 Keychain)。
public final class InMemoryRelayTokenStore: RelayTokenStore {
    private let tokens = Mutex<[String: String]>([:])

    public init() {}

    public func token(memberID: String) throws -> String? {
        tokens.withLock { $0[memberID] }
    }

    public func setToken(_ token: String?, memberID: String) throws {
        tokens.withLock { $0[memberID] = token }
    }
}
