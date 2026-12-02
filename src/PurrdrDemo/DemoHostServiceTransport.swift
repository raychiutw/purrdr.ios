import Foundation
import PurrdrCore
import PurrdrHTTPS

/// Demo 的主機服務傳輸 adapter(#775):尚未實作。
public struct DemoHostServiceTransport: HostServiceTransport {
    public init(host: DemoHost) {}

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        throw HostServiceError.unreachable
    }
}
