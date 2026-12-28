import PurrdrCore

/// 每個 ADE 的狀態與版本(`ade.status`,purrdr.host#509):SSH 橋接、中繼與 HTTPS 共用。
extension HTTPSHostConnection: ADEStatusReading {
    public func readADEs() async throws -> ADEReport? {
        let support = try await herdrSetupSupport()
        let reply = try await withinDeadline(HostCommandDeadline.standard) { connection -> HostServiceProtocol.ServerMessage? in
            guard HostServiceFeature.adeStatus.isAdvertised(in: try await connection.hostServiceInfo().features) else { return nil }
            return try await connection.sendKeepingSession { .adeStatus(.init(requestId: $0)) }.reply
        }
        guard let reply else { return nil }
        if case .errorMessage(let message) = reply { throw HTTPSHostConnection.error(for: message) }
        guard case .adeStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return ADEReport(
            ades: result.ades.map { ADEStatus(id: $0.id, name: $0.name, state: .init($0.state), version: $0.version) },
            system: support.system,
            hasUnrecognizedValue: support.hasUnrecognizedValue || result.ades.contains { $0.state == .unrecognized })
    }
}

extension ADEStatus.State {
    fileprivate init(_ wire: HostServiceProtocol.AdeState) {
        self = switch wire {
        case .available: .available
        case .notRunning: .notRunning
        case .reconnectRequired: .reconnectRequired
        case .unsupportedVersion: .unsupportedVersion
        case .notPaired: .notPaired
        case .notInstalled: .notInstalled
        case .unknown, .unrecognized: .unknown
        }
    }
}
