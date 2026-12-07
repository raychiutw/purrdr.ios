import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 中繼 wire 與框的強韌性(#1069):十六進位解碼、緩衝夾限、算術溢位、框的嚴格解析與轉義。
@Suite("中繼:wire 強韌性")
struct RelayWireRobustnessTests {
    // MARK: - hex

    @Test("十六進位解碼:只收 ASCII 十六進位,非 ASCII、正負號、奇數長度都回 nil(不 trap)")
    func hexDecoding() {
        #expect(HostServiceRelayInstaller.data(hex: "00ff10") == Data([0x00, 0xFF, 0x10]))
        #expect(HostServiceRelayInstaller.data(hex: "") == Data())
        #expect(HostServiceRelayInstaller.data(hex: "+1") == nil)
        #expect(HostServiceRelayInstaller.data(hex: "-1") == nil)
        #expect(HostServiceRelayInstaller.data(hex: "é") == nil)
        #expect(HostServiceRelayInstaller.data(hex: "éé") == nil)
        #expect(HostServiceRelayInstaller.data(hex: "abc") == nil)
        #expect(HostServiceRelayInstaller.data(hex: "zz") == nil)
    }

    // MARK: - 緩衝夾限

    @Test("重送緩衝設定:負值夾成 0,push 不會無窮迴圈")
    func negativeSettingsClamp() {
        let settings = RelayReplaySettings(bytes: -1, frames: -5, retention: .seconds(30))
        #expect(settings.bytes == 0)
        #expect(settings.frames == 0)

        var mutated = RelayReplaySettings()
        mutated.bytes = -10
        mutated.frames = -10
        var buffer = RelaySendBuffer(settings: mutated)
        let now = ContinuousClock.now
        #expect(buffer.push("hello", at: now) == 1)
        #expect(buffer.push("world", at: now) == 2)
        #expect(buffer.lastSent == 2)
    }

    // MARK: - 溢位

    @Test("今日用量:極大值不溢位 trap")
    func usageOverflow() {
        let reset = Date(timeIntervalSince1970: 0)
        let huge = RelayDailyUsage(limit: Int.max, used: Int.max - 1, resetsAt: reset, hosts: [])
        #expect(huge.level == .nearLimit)
        let big = RelayDailyUsage(limit: Int.max, used: Int.max / 2, resetsAt: reset, hosts: [])
        #expect(big.level == .normal)
        let over = RelayDailyUsage(limit: 10, used: Int.max, resetsAt: reset, hosts: [])
        #expect(over.level == .exhausted)
        let normal = RelayDailyUsage(limit: 100, used: 79, resetsAt: reset, hosts: [])
        #expect(normal.level == .normal)
        #expect(RelayDailyUsage(limit: 100, used: 80, resetsAt: reset, hosts: []).level == .nearLimit)
    }

    // MARK: - 框

    private static func plaintext(kind: UInt8, json: String) -> Data { Data([kind]) + Data(json.utf8) }

    @Test("接回請求:v 是 true 不算整數、序號是小數、負數或布林都是格式錯誤")
    func strictRequest() {
        let sid = String(repeating: "a", count: 32)
        let bad: [String] = [
            "{\"v\":true,\"session_id\":\"\(sid)\",\"last_received_seq\":0}",
            "{\"v\":1,\"session_id\":\"\(sid)\",\"last_received_seq\":1.5}",
            "{\"v\":1,\"session_id\":\"\(sid)\",\"last_received_seq\":-1}",
            "{\"v\":1,\"session_id\":\"\(sid)\",\"last_received_seq\":true}",
        ]
        for json in bad {
            var codec = RelayFrameCodec()
            let data = Self.plaintext(kind: 6, json: json)
            #expect(throws: RelayChannelError.corrupted, Comment(rawValue: json)) {
                _ = try codec.decode(data)
            }
        }
    }

    @Test("接回請求:序號大於 Int64.max 仍可解(UInt64),不誤判為損毀")
    func largeSequence() throws {
        let sid = String(repeating: "b", count: 32)
        var codec = RelayFrameCodec()
        let json = "{\"v\":1,\"session_id\":\"\(sid)\",\"last_received_seq\":18446744073709551615}"
        let frame = try codec.decode(Self.plaintext(kind: 6, json: json))
        #expect(frame == .resumeRequest(RelayResumeRequest(sessionID: sid, lastReceivedSeq: UInt64.max)))
    }

    @Test("接回回覆:resumed 是數字 1 不算布林;序號小數是格式錯誤")
    func strictReply() throws {
        let bad: [String] = [
            "{\"v\":1,\"resumed\":1,\"last_received_seq\":0}",
            "{\"v\":1,\"resumed\":true,\"last_received_seq\":2.5}",
            "{\"v\":true,\"resumed\":true,\"last_received_seq\":0}",
        ]
        for json in bad {
            var codec = RelayFrameCodec()
            let data = Self.plaintext(kind: 7, json: json)
            #expect(throws: RelayChannelError.corrupted, Comment(rawValue: json)) {
                _ = try codec.decode(data)
            }
        }
        var codec = RelayFrameCodec()
        let ok = try codec.decode(Self.plaintext(kind: 7, json: "{\"v\":1,\"resumed\":true,\"last_received_seq\":7}"))
        #expect(ok == .resumeReply(.accepted(resumed: true, lastReceivedSeq: 7)))
    }

    @Test("有序號文字:序號 0 不合規格(從 1 起),當格式錯誤")
    func sequenceZeroRejected() {
        var codec = RelayFrameCodec()
        let content = Data([9]) + Data(repeating: 0, count: 8) + Data("hi".utf8)
        #expect(throws: RelayChannelError.corrupted) { _ = try codec.decode(content) }
    }

    @Test("接回請求的 session id 與回覆的 code 含引號、反斜線、控制字元時轉義,JSON 仍然有效")
    func escaping() throws {
        let weirdID = "a\"b\\c\n"
        let encoded = try RelayFrameCodec.encode(.resumeRequest(RelayResumeRequest(sessionID: weirdID, lastReceivedSeq: 3)))
        let object = try JSONSerialization.jsonObject(with: Data(encoded[0].dropFirst())) as? [String: Any]
        #expect(object?["session_id"] as? String == weirdID)

        let weirdCode = "x\"y\\z\u{1}"
        let reply = try RelayFrameCodec.encode(.resumeReply(.rejected(code: weirdCode)))
        let replyObject = try JSONSerialization.jsonObject(with: Data(reply[0].dropFirst())) as? [String: Any]
        let error = replyObject?["error"] as? [String: Any]
        #expect(error?["code"] as? String == weirdCode)
    }
}
