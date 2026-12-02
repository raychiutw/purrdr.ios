import Foundation
import PurrdrCore
import PurrdrHTTPS

/// 紅燈用的空殼:型別存在但不會連線。
public final class InMemoryHostService: HostServiceTransport {
    public typealias Handler = @Sendable (HostServiceProtocol.ClientMessage) -> [HostServiceProtocol.ServerMessage]

    public init(hostServiceVersion: String = "0.19.0", readOnly: Bool = false, handler: @escaping Handler = { _ in [] }) {}

    public var received: [HostServiceProtocol.ClientMessage] { [] }
    public var requests: [HostServiceProtocol.ClientMessage] { [] }
    public var openCount: Int { 0 }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        throw HostServiceError.connectionLost
    }
}

extension HostServiceProtocol.ClientMessage {
    public var requestID: String? { nil }
}
