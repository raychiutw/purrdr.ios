import Foundation
import PurrdrCore
import Testing

/// 同一台主機用兩種連線方式各加一次(#780):由主機 ID 認出，使用者確認才合併。
@Suite("主機合併")
struct HostMergeTests {
    static let sharedHostID = "3f9a1c7e5b2d4a8f9c0e1b2a3d4c5e6f"

    static func sshHost(hostServiceID: String? = sharedHostID, agents: Set<AgentID>? = nil) -> HostConfiguration {
        var host = HostConfiguration(
            id: UUID(), name: "Studio Mac", endpoint: SSHEndpoint(host: "studio-mac", username: "ray"), openSSH: .password)
        host.hostServiceID = hostServiceID
        host.enabledAgents = agents
        return host
    }

    static func httpsHost(hostServiceID: String? = sharedHostID) -> HostConfiguration {
        var host = HostConfiguration(
            id: UUID(), name: "studio.tail1234.ts.net",
            hostService: HostServiceAddress("studio.tail1234.ts.net")!)
        host.hostServiceID = hostServiceID
        return host
    }

    @Test("主機 ID 相同、連線方式不同:問使用者要不要合併")
    func sameHostIDDifferentMethodIsCandidate() {
        let existing = Self.sshHost()
        let added = Self.httpsHost()

        #expect(HostMerge.candidate(for: added, among: [existing])?.id == existing.id)
    }

    @Test("不自動合併:沒有主機 ID 或 ID 不同都不是候選")
    func differentOrMissingIDIsNotCandidate() {
        let added = Self.httpsHost()

        #expect(HostMerge.candidate(for: added, among: [Self.sshHost(hostServiceID: nil)]) == nil)
        #expect(HostMerge.candidate(for: added, among: [Self.sshHost(hostServiceID: "00000000000000000000000000000000")]) == nil)
        #expect(HostMerge.candidate(for: Self.httpsHost(hostServiceID: nil), among: [Self.sshHost()]) == nil)
    }

    @Test("已經有同一種連線方式的主機不是候選(複製的虛擬機或重複加入)")
    func sameMethodIsNotCandidate() {
        #expect(HostMerge.candidate(for: Self.sshHost(), among: [Self.sshHost()]) == nil)
    }

    @Test("選擇不合併的主機之後不再被問")
    func declinedHostIsNotAskedAgain() {
        let existing = Self.sshHost()
        let kept = HostMerge.declined(Self.httpsHost())

        #expect(kept.keepSeparate)
        #expect(HostMerge.candidate(for: Self.httpsHost(), among: [existing, kept]) != nil)
        #expect(HostMerge.candidate(for: kept, among: [existing]) == nil)
        #expect(HostMerge.candidate(for: Self.httpsHost(), among: [kept]) == nil)
    }

    @Test("合併後保留原主機的身分、設定與連線方式,不記備用連線")
    func mergedKeepsExistingAndRecordsNoAlternates() {
        let existing = Self.sshHost(agents: [AgentID(herdrName: "claude")])
        let added = Self.httpsHost()

        let result = HostMerge.merged(existing, with: added)

        #expect(result.host.id == existing.id)
        #expect(result.host.name == "Studio Mac")
        #expect(result.host.enabledAgents == [AgentID(herdrName: "claude")])
        #expect(result.host.connection == existing.connection)
        #expect(result.host.connectionMethod == .openSSH)
        #expect(result.host.alternateConnections.isEmpty)
        #expect(result.retiredID == added.id)
        #expect(result.host.hostServiceID == Self.sharedHostID)
    }

    @Test("合併保留身分釘選:既有的優先,既有沒有才沿用被併入的")
    func mergedKeepsHostIdentityPin() throws {
        let pinA = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        let pinB = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
        var added = Self.httpsHost()
        added.hostIdentityPin = pinB

        #expect(HostMerge.merged(Self.sshHost(), with: added).host.hostIdentityPin == pinB)

        var existing = Self.sshHost()
        existing.hostIdentityPin = pinA
        #expect(HostMerge.merged(existing, with: added).host.hostIdentityPin == pinA)

        #expect(HostMerge.merged(Self.sshHost(), with: Self.httpsHost()).host.hostIdentityPin == nil)
    }

    @Test("舊版存的備用連線欄位原樣保留(讀回、寫出不變)")
    func alternateConnectionsFieldRoundTrips() throws {
        var host = Self.sshHost()
        host.alternateConnections = [Self.httpsHost().connection]

        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))

        #expect(decoded == host)
        #expect(decoded.alternateConnections.map(\.method) == [.https])
    }

    @Test("合併後存檔再讀回來")
    func mergedSurvivesCodableRoundTrip() throws {
        let merged = HostMerge.merged(Self.sshHost(), with: Self.httpsHost()).host

        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(merged))

        #expect(decoded == merged)
    }

    @Test("舊版存的主機(沒有主機 ID、沒有第二種連線)讀得進來")
    func legacyJSONDecodesWithDefaults() throws {
        let legacy = try JSONEncoder().encode(Self.sshHost(hostServiceID: nil))
        var object = try #require(JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        object["hostServiceID"] = nil
        object["alternateConnections"] = nil
        object["keepSeparate"] = nil

        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONSerialization.data(withJSONObject: object))

        #expect(decoded.hostServiceID == nil)
        #expect(decoded.alternateConnections.isEmpty)
        #expect(!decoded.keepSeparate)
    }
}
