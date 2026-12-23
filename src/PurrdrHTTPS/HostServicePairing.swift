import Foundation
import PurrdrCore

/// 連線配對(`POST /v1/pair`)與撤銷自己的裝置權杖(`POST /v1/revoke`)。
public struct HostServicePairing: Sendable {
    private let http: any HostServiceHTTPSending

    public init(http: any HostServiceHTTPSending = URLSessionHostServiceTransport()) {
        self.http = http
    }

    /// 手動配對前看主機出示的 TLS 憑證(purrdr.ios#1569):位址已有指紋(QR)或不是 https 時不探測、視為不必確認。
    public func presentedTLS(of address: HostServiceAddress) async -> TLSPresentation {
        guard address.tlsPin == nil, address.url.scheme == "https" else { return .trusted }
        return await http.presentedTLS(of: address.url)
    }

    /// 以配對碼換這台主機的裝置權杖。`deviceName` 顯示在主機的裝置列表。
    /// `traffic` 有值時回報這次請求的位元組(數據用量,#353)。
    public func pair(
        address: HostServiceAddress, pairingCode: String, deviceName: String, traffic: TrafficRecording? = nil
    ) async throws -> PairedDevice {
        let body = try JSONEncoder().encode(HostServiceProtocol.PairRequest(pairingCode: pairingCode, deviceName: deviceName, deviceApproval: true))
        traffic?(.sent, body.count)
        let response = try await http.post(address.pairURL, bearerToken: nil, body: body, tlsPin: address.tlsPin)
        traffic?(.received, response.body.count)
        guard response.status == 200 else { throw Self.error(from: response) }
        // 200 卻不是配對回應:這個位址上的不是主機服務(例如一般網頁)。
        guard let paired = try? JSONDecoder().decode(HostServiceProtocol.PairResponse.self, from: response.body) else {
            throw HostServiceError.notHostService
        }
        return PairedDevice(
            deviceID: paired.deviceId, deviceToken: paired.deviceToken, readOnly: paired.readOnly, approval: DeviceApproval(paired.approval))
    }

    /// 新裝置查自己的核准狀態(`GET /v1/pair/status`)。限流(429)與連不上丟錯誤,呼叫端稍後再問,不當成拒絕;
    /// 權杖不認得或已撤銷(401)丟 `HostServiceError` 的需要配對種類。
    public func approvalStatus(
        address: HostServiceAddress, deviceToken: String, traffic: TrafficRecording? = nil
    ) async throws -> DeviceApproval {
        let response = try await http.get(address.pairStatusURL, bearerToken: deviceToken, tlsPin: address.tlsPin)
        traffic?(.received, response.body.count)
        guard response.status == 200 else { throw Self.error(from: response) }
        guard let approval = try? JSONDecoder().decode(HostServiceProtocol.PairApproval.self, from: response.body) else {
            throw HostServiceError.notHostService
        }
        return DeviceApproval(approval)
    }

    /// 請主機服務撤銷這支裝置的權杖(刪除主機時)。權杖已失效也算成功。
    public func revoke(address: HostServiceAddress, deviceToken: String, traffic: TrafficRecording? = nil) async throws {
        let response = try await http.post(address.revokeURL, bearerToken: deviceToken, body: nil, tlsPin: address.tlsPin)
        traffic?(.received, response.body.count)
        guard (200..<300).contains(response.status) else {
            let error = Self.error(from: response)
            if (error as? HostServiceError)?.requiresPairing == true { return }
            throw error
        }
    }

    private static func error(from response: HostServiceHTTPResponse) -> any Error {
        guard let message = try? JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: response.body),
              case .errorMessage(let error) = message
        else { return HostServiceError.notHostService }
        return HTTPSHostConnection.error(for: error)
    }
}
