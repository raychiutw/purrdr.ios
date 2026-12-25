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

    static func httpsHost(hostServiceID: String? = sharedHostID, address: String = "studio.tail1234.ts.net") -> HostConfiguration {
        var host = HostConfiguration(
            id: UUID(), name: address,
            hostService: HostServiceAddress(address)!)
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
    func addingKeepsBothConnections() throws {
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
        #expect(try result.addedConnectionID == result.host.connections.element(at: 1).id)
        #expect(result.addedConnectionID == ConnectionID.legacy(for: added.id))
        #expect(result.host.hostServiceID == Self.sharedHostID)
    }

    @Test("加為連線方式不比對身分:兩邊身分不同也照加,各組帶著自己的(J1、J4)")
    func addingDoesNotCompareIdentities() throws {
        let kept = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        let other = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
        var existing = Self.httpsHost()
        existing = existing.settingIdentityPin(kept, for: existing.currentConnectionID)
        var added = Self.httpsHost(address: "other.tail1234.ts.net")
        added = added.settingIdentityPin(other, for: added.currentConnectionID)

        let result = HostMerge.adding(added, to: existing).host

        #expect(result.connections.count == 2)
        #expect(try result.identityPin(of: result.connections.element(at: 0).id) == kept)
        #expect(try result.identityPin(of: result.connections.element(at: 1).id) == other)
    }

    @Test("加為連線方式:被加那組沒有身分時不沿用別組的(身分只屬於那一組)")
    func addedGroupDoesNotInheritIdentity() throws {
        let kept = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        var existing = Self.httpsHost()
        existing = existing.settingIdentityPin(kept, for: existing.currentConnectionID)
        let result = HostMerge.adding(Self.sshHost(), to: existing).host
        #expect(try result.identityPin(of: result.connections.element(at: 1).id) == nil)
    }

    @Test("身分跟著那一組:舊格式的主機層級身分搬到目前使用那組,新格式往返保留每組的身分,舊版讀得到舊欄位(J5)")
    func identityMigratesAndRoundTripsPerGroup() throws {
        let legacy = """
            {"id":"11111111-1111-1111-1111-111111111111","name":"S","connectionMethod":"https",\
            "hostService":"https://studio.tail1234.ts.net","hostIdentityPin":"\(HostKeyFingerprint(rawPublicKey: Data(repeating: 3, count: 32)).stored)"}
            """
        let migrated = try JSONDecoder().decode(HostConfiguration.self, from: Data(legacy.utf8))
        #expect(migrated.currentIdentityPin == HostKeyFingerprint(rawPublicKey: Data(repeating: 3, count: 32)))

        let pinA = HostKeyFingerprint(rawPublicKey: Data(repeating: 4, count: 32))
        let pinB = HostKeyFingerprint(rawPublicKey: Data(repeating: 5, count: 32))
        var host = migrated.addingConnection(.https(HostServiceAddress("b.tail1234.ts.net")!), identityPin: pinB)
        host = try host.settingIdentityPin(pinA, for: host.connections.element(at: 0).id)
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(try decoded.identityPin(of: decoded.connections.element(at: 0).id) == pinA)
        #expect(try decoded.identityPin(of: decoded.connections.element(at: 1).id) == pinB)
        // 舊版 app 讀主機層級欄位:是舊式識別那組的身分。
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(host)) as? [String: Any])
        #expect(object["hostIdentityPin"] as? String == pinA.stored)
    }

    @Test("連線方式換種類時,那一組的身分作廢")
    func changingMethodClearsThatGroupsIdentity() {
        var host = Self.httpsHost()
        host = host.settingIdentityPin(HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32)), for: host.currentConnectionID)
        host.connection = Self.sshHost().connection
        #expect(host.currentIdentityPin == nil)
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
