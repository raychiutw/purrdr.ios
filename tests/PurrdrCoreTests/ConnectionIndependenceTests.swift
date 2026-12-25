import Foundation
@testable import PurrdrCore
import Testing

/// #1379:連線方式各自獨立。身分與待確認狀態屬於每一組(K1、K2),舊資料遷移對準來源(K3)。
@Suite("連線方式各自獨立(核心)")
struct ConnectionIndependenceTests {
    static let pinA = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
    static let pinB = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
    static let addressA = HostServiceAddress("a.tail1234.ts.net")!
    static let addressB = HostServiceAddress("b.tail1234.ts.net")!
    static let addressC = HostServiceAddress("c.tail1234.ts.net")!

    /// 兩組 HTTPS,各記著自己的身分;目前使用第一組。
    static func twoHTTPS() throws -> HostConfiguration {
        var host = HostConfiguration(name: "Studio", hostService: addressA).addingConnection(.https(addressB))
        host = try host.settingIdentityPin(pinA, for: host.connections.element(at: 0).id)
        return try host.settingIdentityPin(pinB, for: host.connections.element(at: 1).id)
    }

    // MARK: K1 取代那一組就重置那一組的身分

    @Test("同步把目前使用那組的位址換掉:只重置那組的身分、只標那組待確認,別組不動(K1、K2)")
    func syncedAddressChangeResetsOnlyThatGroup() throws {
        let host = try Self.twoHTTPS()
        var synced = SyncedHost(host, modifiedAt: Date(timeIntervalSince1970: 1))
        synced.hostService = Self.addressC

        let applied = try #require(synced.applied(to: host))

        #expect(try applied.connections.element(at: 0).connection.hostService == Self.addressC)
        #expect(try applied.identityPin(of: applied.connections.element(at: 0).id) == nil)
        #expect(try applied.needsReconfirmation(of: applied.connections.element(at: 0).id))
        #expect(try applied.identityPin(of: applied.connections.element(at: 1).id) == Self.pinB)
        #expect(try !applied.needsReconfirmation(of: applied.connections.element(at: 1).id))
    }

    @Test("同步來的位址沒變:身分保留")
    func syncedSameAddressKeepsIdentity() throws {
        let host = try Self.twoHTTPS()
        let synced = SyncedHost(host, modifiedAt: Date(timeIntervalSince1970: 1))
        let applied = try #require(synced.applied(to: host))
        #expect(try applied.identityPin(of: applied.connections.element(at: 0).id) == Self.pinA)
        #expect(!applied.needsReconfirmation)
    }

    @Test("取代連線設定的唯一入口:換位址或種類清掉身分,只改不影響端點的欄位則保留")
    func replacementOwnsTheReset() throws {
        let host = try Self.twoHTTPS()
        let id = try host.connections.element(at: 0).id
        #expect(host.replacing(id, with: .https(Self.addressC)))
        #expect(host.replacingConnection(id, with: .https(Self.addressC)).identityPin(of: id) == nil)
        #expect(try host.replacingConnection(id, with: .https(Self.addressC)).identityPin(of: host.connections.element(at: 1).id) == Self.pinB)
        #expect(!host.replacing(id, with: .https(Self.addressA)))
        #expect(host.replacingConnection(id, with: .https(Self.addressA)).identityPin(of: id) == Self.pinA)
    }

    // MARK: K2 待確認屬於每一組

    @Test("待確認狀態屬於每一組:標誰就是誰,連線閘門看目前使用那組")
    func reconfirmationIsPerGroup() throws {
        let host = try Self.twoHTTPS()
        let second = try host.connections.element(at: 1).id
        let flagged = host.settingNeedsReconfirmation(true, for: second)
        #expect(!flagged.needsReconfirmation)  // 目前使用是第一組
        #expect(flagged.needsReconfirmation(of: second))
        #expect(flagged.currentPinToVerify == Self.pinA)
        #expect(flagged.selectingConnection(second).needsReconfirmation)
        #expect(flagged.selectingConnection(second).currentPinToVerify == nil)  // 位址未確認時舊身分不算數
    }

    @Test("每組的身分與待確認往返保存")
    func perGroupStateRoundTrips() throws {
        let base = try Self.twoHTTPS()
        let host = try base.settingNeedsReconfirmation(true, for: base.connections.element(at: 1).id)
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(try decoded.identityPin(of: decoded.connections.element(at: 0).id) == Self.pinA)
        #expect(try decoded.identityPin(of: decoded.connections.element(at: 1).id) == Self.pinB)
        #expect(try !decoded.needsReconfirmation(of: decoded.connections.element(at: 0).id))
        #expect(try decoded.needsReconfirmation(of: decoded.connections.element(at: 1).id))
    }

    // MARK: K3 遷移對準來源

    /// 舊資料:目前使用是 SSH(舊式識別那組),另有一組 HTTPS;主機層級的身分是主機服務(HTTPS)指紋。
    static func sshPlusHTTPS() -> HostConfiguration {
        HostConfiguration(name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "ray"), openSSH: .password)
            .addingConnection(.https(addressA))
    }

    /// 模擬舊版 app 改存:只保留它認得的欄位(主機層級的身分與待確認旗標),丟掉每組自己的身分欄位。
    static func rewrittenByOlderApp(_ host: HostConfiguration) throws -> HostConfiguration {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(host)) as? [String: Any])
        var items = try #require(object["connections"] as? [[String: Any]])
        for index in items.indices {
            items[index].removeValue(forKey: "identityPin")
            items[index].removeValue(forKey: "needsReconfirmation")
        }
        object["connections"] = items
        return try JSONDecoder().decode(HostConfiguration.self, from: JSONSerialization.data(withJSONObject: object))
    }

    @Test("舊資料(目前使用是 SSH、另有 HTTPS 組):主機層級身分遷移給 HTTPS 組,不是目前使用那組(K3)")
    func legacyPinMigratesToTheHTTPSGroup() throws {
        let host = Self.sshPlusHTTPS()
        let httpsID = try host.connections.element(at: 1).id
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(host)) as? [String: Any])
        object["hostIdentityPin"] = Self.pinA.stored  // 舊資料:主機層級
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(try decoded.currentConnectionID == host.connections.element(at: 0).id)
        #expect(try decoded.identityPin(of: decoded.connections.element(at: 0).id) == nil)
        #expect(decoded.identityPin(of: httpsID) == Self.pinA)
    }

    @Test("舊版 app 讀新格式、改存後再讀回:身分落在原本的那一組")
    func pinSurvivesAnOlderAppRewrite() throws {
        let host = Self.sshPlusHTTPS()
        let httpsID = try host.connections.element(at: 1).id
        let pinned = host.settingIdentityPin(Self.pinB, for: httpsID)
        let readBack = try Self.rewrittenByOlderApp(pinned)
        #expect(readBack.identityPin(of: httpsID) == Self.pinB)
        #expect(try readBack.identityPin(of: readBack.connections.element(at: 0).id) == nil)
    }

    // MARK: 引擎只重置一組

    @Test("某一組身分改變:只解除那一組被擋下的狀態,別組的封鎖不動")
    func resetIdentityBlockTouchesOnlyThatPath() {
        let a = ConnectionID(UUID()), b = ConnectionID(UUID()), c = ConnectionID(UUID())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var engine = ConnectionFailoverEngine(
            paths: [.init(id: a, isRelay: false), .init(id: b, isRelay: false), .init(id: c, isRelay: false)], enabled: true,
            allowsRelay: false, configuredCurrent: a, now: now)
        _ = engine.note(.unusable(.identityMismatch), now: now)  // a 被擋,換到 b
        _ = engine.note(.unusable(.identityMismatch), now: now)  // b 被擋,換到 c
        #expect(engine.skipped[a] == .identityMismatch && engine.skipped[b] == .identityMismatch)
        engine.resetIdentityBlock(of: a)
        #expect(engine.skipped[a] == nil)
        #expect(engine.skipped[b] == .identityMismatch)
    }

    @Test("兩個身分是否相同只有一份規則:中繼公鑰大小寫不同視為同一身分(雜湊也一致),不同種類不相等")
    func identityEqualityNormalizesRelayKey() {
        let lower = ConnectionIdentity.relayPublicKey(String(repeating: "ab", count: 32))
        let upper = ConnectionIdentity.relayPublicKey(String(repeating: "AB", count: 32))
        #expect(lower == upper)
        #expect(Set([lower, upper]).count == 1)
        #expect(lower != .relayPublicKey(String(repeating: "cd", count: 32)))
        let pin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        #expect(ConnectionIdentity.hostService(pin) != .hostKey(pin))
    }
}
