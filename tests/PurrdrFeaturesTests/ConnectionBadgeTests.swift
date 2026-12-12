import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 主機清單列的連線方式標示(#1270、ADR-0033):連線方式 × 狀態 → 圖示、文字、VoiceOver。
@Suite("主機清單列的連線方式標示")
struct ConnectionBadgeTests {
    private static let offline = HostOverview.Status.offline(message: "x", lastConnected: nil)

    private func badge(
        _ method: HostConfiguration.ConnectionMethod?, _ status: HostOverview.Status = .online,
        marker: ConnectionBadge.Marker? = nil, tried: Int? = nil
    ) -> ConnectionBadge? {
        ConnectionBadge(method: method, status: status, marker: marker, triedCount: tried)
    }

    @Test("連線方式的圖示與文字")
    func methods() throws {
        let tailscale = try #require(badge(.tailscaleSSH))
        #expect(tailscale.symbol == "network")
        #expect(tailscale.text == "Tailscale (SSH)")
        #expect(try #require(badge(.https)).symbol == "lock")
        #expect(try #require(badge(.https)).text == "Tailscale (Secure Connection)")
        #expect(try #require(badge(.openSSH)).symbol == "terminal")
        #expect(try #require(badge(.openSSH)).text == "SSH")
        let relay = try #require(badge(.relay))
        #expect(relay.symbol == "point.3.connected.trianglepath.dotted")
        #expect(relay.text == "Relay Mode · Uses Quota")
    }

    @Test("VoiceOver 念完整句子")
    func voiceOver() throws {
        #expect(try #require(badge(.https)).voiceOver == "Connected through Tailscale (Secure Connection)")
        #expect(try #require(badge(.tailscaleSSH)).voiceOver == "Connected through Tailscale (SSH)")
        #expect(try #require(badge(.relay)).voiceOver == "Connected through Relay Mode, uses your Cloudflare free quota")
        #expect(try #require(badge(.openSSH, .connecting)).voiceOver == "Through SSH")
    }

    @Test("連線中與連不上:只補狀態列沒有的資訊(哪個方式、已試幾種),不重複「連線中」「連不上」")
    func states() throws {
        let connecting = try #require(badge(.https, .connecting))
        #expect(connecting.text == "Tailscale (Secure Connection)")
        #expect(connecting.symbol == "lock")
        #expect(try #require(badge(.tailscaleSSH, .connecting)).voiceOver == "Through Tailscale (SSH)")
        let offline = try #require(badge(.https, Self.offline, tried: 3))
        #expect(offline.symbol == "exclamationmark.triangle")
        #expect(offline.text == "Tried 3 connection methods")
        #expect(offline.voiceOver == "Tried 3 connection methods")
        let single = try #require(badge(.openSSH, Self.offline, tried: 1))
        #expect(single.text == "SSH")
        #expect(single.voiceOver == "Couldn’t connect through SSH")
        #expect(try #require(badge(.https, Self.offline)).text == "Tailscale (Secure Connection)")
        #expect(try #require(badge(.https, Self.offline)).voiceOver == "Couldn’t connect through Tailscale (Secure Connection)")
        #expect(try #require(badge(.tailscaleSSH, Self.offline)).voiceOver == "Couldn’t connect through Tailscale (SSH)")
    }

    @Test("備援中與已改用是兩件事")
    func markers() throws {
        let failover = try #require(badge(.relay, marker: .failedOver))
        #expect(failover.symbol == "arrow.triangle.2.circlepath")
        #expect(failover.text == "Backup in Use · Relay Mode")
        #expect(failover.voiceOver == "Using a backup connection through Relay Mode")
        let manual = try #require(badge(.openSSH, marker: .switched))
        #expect(manual.symbol == "arrow.triangle.swap")
        #expect(manual.text == "Switched to SSH")
        #expect(manual.voiceOver == "Switched to SSH")
        let ssh = try #require(badge(.tailscaleSSH, marker: .failedOver))
        #expect(ssh.text == "Backup in Use · Tailscale (SSH)")
        #expect(ssh.voiceOver == "Using a backup connection through Tailscale (SSH)")
        let https = try #require(badge(.https, marker: .failedOver))
        #expect(https.text == "Backup in Use · Tailscale (Secure Connection)")
        #expect(try #require(badge(.https, marker: .switched)).text == "Switched to Tailscale (Secure Connection)")
        #expect(try #require(badge(.tailscaleSSH, marker: .switched)).voiceOver == "Switched to Tailscale (SSH)")
        // 連不上時異常優先,不顯示備援標示。
        #expect(try #require(badge(.relay, Self.offline, marker: .failedOver)).symbol == "exclamationmark.triangle")
    }

    @Test("沒有標示的狀態")
    func none() {
        #expect(badge(nil, .demo) == nil)
        #expect(badge(.https, .demo) == nil)
        #expect(badge(.https, .needsPairing) == nil)
        #expect(badge(.https, .needsReconfirmation) == nil)
        #expect(badge(.https, .herdrTooOld(version: "0.9")) == nil)
    }

    @Test("唯讀也算已連線")
    func readOnly() throws {
        #expect(try #require(badge(.https, .readOnly)).text == "Tailscale (Secure Connection)")
    }
}
