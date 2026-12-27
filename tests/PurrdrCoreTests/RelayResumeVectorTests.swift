import Foundation
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 中繼接回與序號補送對拍(#982、purrdr.host#ADR-0029):以 purrdr.host 的 `fixtures/relay-resume/vectors.json`
/// 逐案比對 app 端的框格式、重送緩衝、接收端去重與 ack 時機。向量是主機端手寫的規格,不是從實作算出來的。
@Suite("中繼接回:對拍 purrdr.host 的測試向量")
struct RelayResumeVectorTests {
    private let root: [String: Any]

    init() throws {
        root = try #require(try JSONSerialization.jsonObject(with: Fixtures.relayResumeVectors()) as? [String: Any])
    }

    private static func bytes(hex: String) -> Data {
        var result: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex, let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) {
            result.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        return Data(result)
    }

    private func cases(_ key: String) -> [[String: Any]] { root[key] as? [[String: Any]] ?? [] }

    private static func name(of frame: RelayFrame) -> String {
        switch frame {
        case .resumeRequest: "resume_request"
        case .resumeReply: "resume_reply"
        case .sequencedText: "sequenced_text"
        case .ack: "ack"
        default: "other"
        }
    }

    // MARK: - 框

    @Test("明文框:解碼得到該有的種類,再編碼回同樣的位元組")
    func framesDecodeAndEncode() throws {
        let frames = cases("frames")
        #expect(frames.count >= 6)
        for entry in frames {
            let name = try #require(entry["name"] as? String)
            let plaintext = Self.bytes(hex: try #require(entry["plaintext"] as? String))
            var codec = RelayFrameCodec()

            let frame = try #require(try codec.decode(plaintext), Comment(rawValue: name))

            #expect(Self.name(of: frame) == entry["decodes_to"] as? String, Comment(rawValue: name))
            #expect(try RelayFrameCodec.encode(frame) == [plaintext], Comment(rawValue: name))
        }
    }

    @Test("接回請求與回覆的內容欄位解出來")
    func resumeFieldsDecode() throws {
        var codec = RelayFrameCodec()
        let request = try codec.decode(Self.bytes(
            hex: "067b2276223a312c2273657373696f6e5f6964223a223030313132323333343435353636373738383939616162626363646465656666222c226c6173745f72656365697665645f736571223a377d"))
        #expect(request == .resumeRequest(RelayResumeRequest(sessionID: root["session_id"] as? String ?? "", lastReceivedSeq: 7)))

        let reply = try codec.decode(Self.bytes(hex: "077b2276223a312c22726573756d6564223a66616c73652c226c6173745f72656365697665645f736571223a307d"))
        #expect(reply == .resumeReply(.accepted(resumed: false, lastReceivedSeq: 0)))
        let text = try codec.decode(Self.bytes(hex: "09000000000000010268656c6c6f"))
        #expect(text == .sequencedText(seq: 258, text: "hello"))
        #expect(try codec.decode(Self.bytes(hex: "0a000000000000012c")) == .ack(300))
    }

    @Test("超過一段的有序號文字:每段同一個序號,最後一段種類 9、其餘 8")
    func multiPart() throws {
        let framing = try #require(root["framing"] as? [String: Any])
        let multi = try #require(framing["multi_part"] as? [String: Any])
        let parts = try #require(multi["parts"] as? [[String: Any]])
        let total = parts.compactMap { $0["content_bytes"] as? Int }.reduce(0, +)

        let plaintexts = try RelayFrameCodec.encode(.sequencedText(seq: 9, text: String(repeating: "x", count: total)))

        #expect(plaintexts.count == parts.count)
        for (plaintext, part) in zip(plaintexts, parts) {
            #expect(try Int(plaintext.element(at: 0)) == part["kind"] as? Int)
            #expect(plaintext.dropFirst().prefix(8).reduce(0) { $0 << 8 | Int($1) } == part["seq"] as? Int)
            #expect(plaintext.count - 9 == part["content_bytes"] as? Int)
        }
        // 重組回同一則。
        var codec = RelayFrameCodec()
        var last: RelayFrame?
        for plaintext in plaintexts { last = try codec.decode(plaintext) }
        #expect(last == .sequencedText(seq: 9, text: String(repeating: "x", count: total)))
    }

    @Test("格式錯誤的框序列:結果與向量一致(拒絕、等待更多分段、不認得的接回版本)")
    func malformed() throws {
        let framing = try #require(root["framing"] as? [String: Any])
        let entries = try #require(framing["malformed"] as? [[String: Any]])
        #expect(entries.count >= 6)
        for entry in entries {
            let name = try #require(entry["name"] as? String)
            let plaintexts = try #require(entry["plaintexts"] as? [String]).map(Self.bytes(hex:))
            let results = try #require(entry["results"] as? [String])
            var codec = RelayFrameCodec()
            for (plaintext, expected) in zip(plaintexts, results) {
                let outcome: String
                do {
                    outcome = try codec.decode(plaintext) == nil ? "waiting_for_more_parts" : "frame"
                } catch RelayChannelError.unsupportedResumeVersion {
                    outcome = "resume_unsupported_version"
                } catch RelayChannelError.corrupted {
                    outcome = "rejected"
                }
                #expect(outcome == expected, Comment(rawValue: name))
            }
        }
    }

    // MARK: - 重送緩衝

    @Test("重送緩衝:上限、過期、ack 與補送範圍都與向量一致")
    func sendBuffer() throws {
        let entries = cases("send_buffer")
        #expect(entries.count >= 7)
        for entry in entries {
            let name = try #require(entry["name"] as? String)
            let settings = try #require(entry["settings"] as? [String: Any])
            let base = ContinuousClock.now
            var buffer = RelaySendBuffer(settings: RelayReplaySettings(
                bytes: settings["bytes"] as? Int ?? 0, frames: settings["frames"] as? Int ?? 0,
                retention: .seconds(settings["retention_seconds"] as? Int ?? 0)))
            for push in try #require(entry["pushes"] as? [[String: Any]]) {
                buffer.push(push["text"] as? String ?? "", at: base.advanced(by: .seconds(push["at_seconds"] as? Int ?? 0)))
            }
            if let through = entry["ack_through"] as? Int { buffer.acknowledge(through: UInt64(through)) }
            let now = base.advanced(by: .seconds(entry["now_seconds"] as? Int ?? 0))
            let peers = try #require(entry["peer_last_received"] as? [Int])
            let expected = try #require(entry["expect"] as? [Any])
            #expect(peers.count == expected.count)

            for (peer, want) in zip(peers, expected) {
                let got = buffer.replay(after: UInt64(peer), at: now)
                if want is NSNull {
                    #expect(got == nil, Comment(rawValue: "\(name) peer=\(peer)"))
                } else {
                    let pairs = try (want as? [[Any]] ?? []).map { try "\($0.element(at: 0)):\($0.element(at: 1))" }
                    #expect(got?.map { "\($0.seq):\($0.text)" } == pairs, Comment(rawValue: "\(name) peer=\(peer)"))
                }
            }
        }
    }

    // MARK: - 接收端

    @Test("接收端去重:依序交付、重送丟掉、缺號視為錯誤")
    func receive() throws {
        let entries = cases("receive")
        #expect(entries.count >= 2)
        for entry in entries {
            let name = try #require(entry["name"] as? String)
            var state = RelayReceiveState(now: ContinuousClock.now)
            let arrivals = try #require(entry["arrivals"] as? [Int])
            let expected = try #require(entry["expect"] as? [String])
            let got = arrivals.map { seq -> String in
                switch state.arrive(UInt64(seq)) {
                case .deliver: "deliver"
                case .duplicate: "duplicate"
                case .gap: "gap"
                }
            }
            #expect(got == expected, Comment(rawValue: name))
            #expect(state.lastReceived == UInt64(entry["last_received_after"] as? Int ?? -1), Comment(rawValue: name))
        }
    }

    @Test("ack 時機:有待確認的訊息,而且累積 16 則或距離上次送出超過 1 秒")
    func ackPolicy() throws {
        let entries = cases("ack_policy")
        #expect(!entries.isEmpty)
        for entry in entries {
            let name = try #require(entry["name"] as? String)
            let base = ContinuousClock.now
            var state = RelayReceiveState(now: base)
            for step in try #require(entry["steps"] as? [[String: Any]]) {
                if let seq = step["arrive"] as? Int {
                    _ = state.arrive(UInt64(seq))
                } else if let at = step["acked_at_ms"] as? Int {
                    state.acknowledged(at: base.advanced(by: .milliseconds(at)))
                } else if let at = step["check_at_ms"] as? Int, let due = step["ack_due"] as? Bool {
                    #expect(state.ackDue(at: base.advanced(by: .milliseconds(at))) == due, Comment(rawValue: "\(name) @\(at)ms"))
                }
            }
        }
    }
}
