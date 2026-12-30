import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// `herdr.update.check`／`herdr.update`／`herdr.update.status`(#1733、purrdr.host#575):中繼與 HTTPS 共用。
@Suite("herdr 代為更新:主機服務")
struct HTTPSHerdrUpdateTests {
    private static func service(features: [String] = ["herdr_update"], readOnly: Bool = false) -> InMemoryHostService {
        InMemoryHostService(readOnly: readOnly, features: features) { message in
            switch message {
            case .herdrUpdateCheck(let request):
                [.herdrUpdateCheckResult(.init(
                    requestId: request.requestId, installedVersion: "0.9.3", runningVersion: "0.9.2", latestVersion: "0.9.6",
                    updateAvailable: true, method: .homebrew, command: "brew upgrade herdr"))]
            case .herdrUpdate(let request):
                [.herdrUpdateResult(.init(
                    requestId: request.requestId, phase: .failed, fromVersion: "0.9.3", failure: .packageManager, detail: "log",
                    command: "brew upgrade herdr"))]
            case .herdrUpdateStatus(let request):
                [.herdrUpdateStatusResult(.init(requestId: request.requestId, phase: .done, fromVersion: "0.9.3", toVersion: "0.9.6"))]
            default:
                InMemoryHostService.rejectsUnhandled(message)
            }
        }
    }

    @Test("三個訊息轉成領域型別")
    func maps() async throws {
        let connection = Self.service().connection()

        #expect(try await connection.herdrUpdateCheck() == .init(
            installedVersion: "0.9.3", runningVersion: "0.9.2", latestVersion: "0.9.6", updateAvailable: true, method: .homebrew,
            command: "brew upgrade herdr"))
        #expect(try await connection.startHerdrUpdate() == .init(
            .failed(.packageManager, detail: "log", command: "brew upgrade herdr"), fromVersion: "0.9.3"))
        #expect(try await connection.herdrUpdateStatus() == .init(.done, fromVersion: "0.9.3", toVersion: "0.9.6"))
    }

    @Test("沒有 herdr_update:不送")
    func requiresCapability() async throws {
        let service = Self.service(features: [])
        let connection = service.connection()

        await #expect(throws: HostServiceError.self) { _ = try await connection.herdrUpdateCheck() }
        await #expect(throws: HostServiceError.self) { _ = try await connection.startHerdrUpdate() }

        #expect(!service.received.contains { if case .herdrUpdate = $0 { true } else { if case .herdrUpdateCheck = $0 { true } else { false } } })
    }
}
