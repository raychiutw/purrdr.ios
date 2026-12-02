import Foundation
import PurrdrCore
import PurrdrHTTPS

/// 一直連不上的示範主機(Build Box)的主機服務傳輸:每次開連線都立刻失敗，不連網。
public struct DemoUnreachableHostServiceTransport: HostServiceTransport {
    public init() {}

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        throw HostServiceError.unreachable
    }
}
