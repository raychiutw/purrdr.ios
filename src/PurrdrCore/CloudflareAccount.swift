/// 權杖看得到的一個 Cloudflare 帳號。
public struct CloudflareAccount: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}
