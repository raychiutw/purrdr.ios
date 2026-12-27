import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 主機端算的顯示欄位共用案例(purrdr.host#349、spec #1401):測試替身(扮演主機)的結果要等於案例的期望,
/// 且 app 的解碼讀得到(替身與主機服務的一致性由同一份案例守住)。
@Suite("主機顯示欄位的共用案例")
struct HostDisplayFieldsSharedCasesTests {
    static func cases(_ file: String) throws -> [[String: Any]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/\(file)")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(root["cases"] as? [[String: Any]])
    }

    @Test("上傳清單:替身與案例一致,app 解碼後相同")
    func uploadList() throws {
        var compared = 0
        for object in try Self.cases("upload-list-cases.json") {
            let name = object["name"] as? String ?? ""
            let role = object["role"] as? String ?? "user"
            let parts = object["parts"] as? [[String: Any]] ?? []
            let texts = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            let images = parts.reduce(0) { $0 + ($1["type"] as? String == "images" ? $1["count"] as? Int ?? 0 : 0) }
            let standIn = role == "user" ? HostSideDisplayFields.uploads(texts: texts, images: images) : nil
            var message: [String: Any] = ["id": "m", "role": role, "parts": []]
            if let expected = object["expected"] as? [String: Any] { message["uploads"] = expected }
            let json = String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self)
            let decoded = try #require(JournalMessageDecoder.decode(json))
            #expect(standIn == decoded.uploads, "案例:\(name)")
            compared += 1
        }
        #expect(compared > 20)
    }

    @Test("工具顯示名稱:替身與案例一致")
    func toolDisplayName() throws {
        for object in try Self.cases("tool-display-name-cases.json") {
            #expect(HostSideDisplayFields.displayName(ofTool: object["tool"] as? String ?? "") == object["expected"] as? String, "\(object["name"] ?? "")")
        }
    }

    @Test("模型顯示名稱:替身與案例一致")
    func modelDisplayName() throws {
        for object in try Self.cases("model-display-cases.json") {
            #expect(HostSideDisplayFields.displayName(ofModel: object["model"] as? String ?? "") == object["expected"] as? String, "\(object["name"] ?? "")")
        }
    }

    @Test("對話訊息的 toolCall displayName 與委派 modelDisplay 解碼成欄位;沒帶就是 nil")
    func decodesDisplayFields() throws {
        let json = #"{"id":"m","role":"assistant","parts":[{"type":"toolCall","name":"mcp__a__b","displayName":"a b","input":"","id":"t"},{"type":"toolCall","name":"Bash","input":""},{"type":"delegation","kind":"subagent","model":"claude-opus-5-5","modelDisplay":"Opus 5.5","isBackground":false}]}"#
        let message = try #require(JournalMessageDecoder.decode(json))
        guard case .toolCall(_, _, _, _, let first) = try message.parts.element(at: 0), case .toolCall(_, _, _, _, let second) = try message.parts.element(at: 1),
              case .delegation(let call) = try message.parts.element(at: 2) else { Issue.record("片段形狀不對"); return }
        #expect(first == "a b")
        #expect(second == nil)
        #expect(call.modelDisplay == "Opus 5.5")
    }

    @Test("session 標題:替身與案例一致(title_is_default、session_title)")
    func sessionTitle() throws {
        let cases = try Self.cases("session-title-cases.json")
        for object in cases {
            let agent = object["agent"] as? String
            let reading = HostSideDisplayFields.sessionTitle(
                agent: agent == "null" ? nil : agent, herdrTitle: object["herdr_session_title"] as? String, terminalTitle: object["title"] as? String)
            let expected = try #require(object["expected"] as? [String: Any])
            #expect(reading.isDefault == expected["title_is_default"] as? Bool, "\(object["name"] ?? "")")
            #expect(reading.title == expected["session_title"] as? String, "\(object["name"] ?? "")")
        }
        #expect(cases.count > 30)
    }
}
