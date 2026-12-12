import Foundation

/// 後台記的會員中繼綁定(`GET /v1/members/me/relay-binding`,purrdr.server#98):都是非機密資料,後台不存 Cloudflare 權杖。
public struct RelayBinding: Sendable, Equatable {
    public var accountID: String
    /// `wss://<網域>`。
    public var relayURL: String
    public var relayVersion: String
    /// 上次更新中繼的裝置(後台的裝置 id)。
    public var updatedDeviceID: String
    public var updatedAt: Date?
    /// 這個 Cloudflare 帳號還有其他會員綁定。
    public var sharedWithOtherMembers: Bool
    /// 中繼版本低於後台要求的最低版本。
    public var updateRequired: Bool
    public var minRelayVersion: String?
    public var tokens: [RelayBindingToken]

    public init(
        accountID: String, relayURL: String, relayVersion: String, updatedDeviceID: String, updatedAt: Date? = nil,
        sharedWithOtherMembers: Bool = false, updateRequired: Bool = false, minRelayVersion: String? = nil, tokens: [RelayBindingToken] = []
    ) {
        self.accountID = accountID
        self.relayURL = relayURL
        self.relayVersion = relayVersion
        self.updatedDeviceID = updatedDeviceID
        self.updatedAt = updatedAt
        self.sharedWithOtherMembers = sharedWithOtherMembers
        self.updateRequired = updateRequired
        self.minRelayVersion = minRelayVersion
        self.tokens = tokens
    }

    /// 最晚到期的權杖到期日(沒有權杖或都沒有到期日是 `nil`)。
    public var latestTokenExpiry: Date? { tokens.compactMap(\.expiresAt).max() }
}

/// 後台記的一筆權杖資訊(只有權杖 ID 與到期日)。
public struct RelayBindingToken: Sendable, Equatable {
    public var tokenID: String
    public var expiresAt: Date?
    public var deviceID: String

    public init(tokenID: String, expiresAt: Date?, deviceID: String) {
        self.tokenID = tokenID
        self.expiresAt = expiresAt
        self.deviceID = deviceID
    }
}

/// 後台的中繼綁定介面(`MemberSession` 實作):部署模組只靠它回報,測試換成假的。
public protocol RelayBindingBackend: Sendable {
    /// 沒綁定是 `nil`。
    func relayBinding() async throws -> RelayBinding?
    func bindRelay(accountID: String, relayURL: String, relayVersion: String, deviceID: String) async throws
    /// 同一個 `tokenID` 重報只更新到期日與裝置。
    func reportRelayToken(tokenID: String, expiresAt: Date?, deviceID: String) async throws
    /// 解綁(後台冪等):清掉綁定與權杖清單、不再發中繼憑證。
    func unbindRelay() async throws
}

/// 中繼綁定 wire 的編解碼。
enum RelayBindingWire {
    struct TokenReport: Encodable {
        var tokenId: String
        /// 沒有到期日時送 `null`。
        var expiresAt: String?
        var deviceId: String

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(tokenId, forKey: .tokenId)
            try container.encode(expiresAt, forKey: .expiresAt)
            try container.encode(deviceId, forKey: .deviceId)
        }

        private enum CodingKeys: String, CodingKey { case tokenId, expiresAt, deviceId }
    }

    private struct Envelope: Decodable {
        var binding: Body?
    }

    private struct Body: Decodable {
        var accountId: String
        var relayUrl: String
        var relayVersion: String
        var updatedDeviceId: String
        var updatedAt: String?
        var sharedWithOtherMembers: Bool?
        var updateRequired: Bool?
        var minRelayVersion: String?
        var tokens: [Token]?

        struct Token: Decodable {
            var tokenId: String
            var expiresAt: String?
            var deviceId: String
        }
    }

    static func decode(_ data: Data) throws -> RelayBinding? {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { throw BackendError.invalidResponse }
        guard let body = envelope.binding else { return nil }
        return RelayBinding(
            accountID: body.accountId, relayURL: body.relayUrl, relayVersion: body.relayVersion, updatedDeviceID: body.updatedDeviceId,
            updatedAt: body.updatedAt.flatMap(parse), sharedWithOtherMembers: body.sharedWithOtherMembers ?? false,
            updateRequired: body.updateRequired ?? false, minRelayVersion: body.minRelayVersion,
            tokens: (body.tokens ?? []).map { RelayBindingToken(tokenID: $0.tokenId, expiresAt: $0.expiresAt.flatMap(parse), deviceID: $0.deviceId) })
    }

    static func parse(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: text) ?? fractional.date(from: text)
    }

    static func format(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
