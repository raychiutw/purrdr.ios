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

    @Test("加為連線方式:保留原主機的身分與設定,被加的連線附成第二組、兩組都在")
    func addingKeepsBothConnections() {
        let existing = Self.sshHost(agents: [AgentID(herdrName: "claude")])
        let added = Self.httpsHost()

        let result = HostMerge.adding(added, to: existing)

        #expect(result.host.id == existing.id)
        #expect(result.host.name == "Studio Mac")
        #expect(result.host.enabledAgents == [AgentID(herdrName: "claude")])
        #expect(result.host.connection == existing.connection)  // 目前使用不變
        #expect(result.host.connections.map(\.connection) == [existing.connection, added.connection])
        #expect(result.host.alternateConnections.isEmpty)
        #expect(result.retiredID == added.id)
        #expect(result.addedConnectionID == result.host.connections[1].id)
        #expect(result.addedConnectionID == ConnectionID.legacy(for: added.id))
        #expect(result.host.hostServiceID == Self.sharedHostID)
    }

    @Test("身分驗證:兩邊都有身分釘選且相同才算比對通過")
    func identityMatched() {
        let pin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        var existing = Self.sshHost()
        existing.hostIdentityPin = pin
        var added = Self.httpsHost()
        added.hostIdentityPin = pin
        #expect(HostMerge.identity(existing: existing, added: added) == .matched)
    }

    @Test("身分驗證:兩邊都有身分釘選卻不同,一律不符(擋下)")
    func identityMismatch() {
        var existing = Self.sshHost()
        existing.hostIdentityPin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        var added = Self.httpsHost()
        added.hostIdentityPin = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
        #expect(HostMerge.identity(existing: existing, added: added) == .mismatch)
    }

    @Test("身分驗證:中繼的 Noise 公鑰兩邊都有時也要比對")
    func relayKeysAreCompared() throws {
        func relayHost(_ key: Character) -> HostConfiguration {
            var host = HostConfiguration(
                name: "R", connection: .relay(RelayAddress(keyHash: String(repeating: "a", count: 64), hostPublicKey: String(repeating: key, count: 64))!))
            host.hostServiceID = Self.sharedHostID
            return host
        }
        #expect(HostMerge.identity(existing: relayHost("b"), added: relayHost("b")) == .matched)
        #expect(HostMerge.identity(existing: relayHost("b"), added: relayHost("c")) == .mismatch)
    }

    @Test("身分驗證:新組沒有可比對的釘選(例如舊版主機服務不出示身分),要使用者明確確認")
    func identityUnverifiable() {
        var existing = Self.sshHost()
        existing.hostIdentityPin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        #expect(HostMerge.identity(existing: existing, added: Self.httpsHost()) == .unverifiable)
        #expect(HostMerge.identity(existing: Self.sshHost(), added: Self.httpsHost()) == .unverifiable)
    }

    @Test("身分驗證:SSH host key 與主機服務身分是不同的金鑰,不互相比對")
    func sshHostKeyIsNotComparedWithServiceIdentity() {
        var existing = Self.sshHost()
        var settings = existing.ssh!
        settings.hostKeyPin = HostKeyFingerprint(rawPublicKey: Data(repeating: 9, count: 32))
        existing.connection = .openSSH(settings, authentication: .password)
        var added = Self.httpsHost()
        added.hostIdentityPin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        #expect(HostMerge.identity(existing: existing, added: added) == .unverifiable)
    }

    @Test("加為連線方式:既有主機沒有身分釘選時沿用被加那台的(hostIdentityPin 是主機層級)")
    func addingAdoptsPinWhenExistingHasNone() {
        let pin = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
        var added = Self.httpsHost()
        added.hostIdentityPin = pin
        #expect(HostMerge.adding(added, to: Self.sshHost()).host.hostIdentityPin == pin)
    }

    @Test("加為連線方式:既有主機已有身分釘選就以既有的為準")
    func addingKeepsExistingPin() {
        let kept = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        var existing = Self.sshHost()
        existing.hostIdentityPin = kept
        var added = Self.httpsHost()
        added.hostIdentityPin = kept
        #expect(HostMerge.adding(added, to: existing).host.hostIdentityPin == kept)
        #expect(HostMerge.adding(Self.httpsHost(), to: existing).host.hostIdentityPin == kept)
    }

    @Test("舊版存的備用連線欄位原樣保留(讀回、寫出不變)")
    func alternateConnectionsFieldRoundTrips() throws {
        var host = Self.sshHost()
        host.alternateConnections = [Self.httpsHost().connection]

        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))

        #expect(decoded == host)
        #expect(decoded.alternateConnections.map(\.method) == [.https])
    }

    @Test("加為連線方式後存檔再讀回來")
    func mergedSurvivesCodableRoundTrip() throws {
        let merged = HostMerge.adding(Self.httpsHost(), to: Self.sshHost()).host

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
