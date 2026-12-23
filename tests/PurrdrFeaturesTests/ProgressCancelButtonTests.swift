import Foundation
import Testing

@testable import PurrdrFeatures

/// 連線中、等待核准、確認主機身分的「取消」是底部次要按鈕;新增流程的 sheet 左上一律 ✕(#1630、#1632)。
@Suite("連線流程的取消按鈕")
struct ProgressCancelButtonTests {
    private static func source(_ name: String) throws -> String {
        try String(
            contentsOf: URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "src/PurrdrFeatures/\(name)"), encoding: .utf8)
    }

    /// 這一顆按鈕自己的宣告:識別碼往前到最近的 `Button(`。不能看固定字數的前後文,隔壁按鈕的樣式會讓它通過。
    private static func button(_ identifier: String, in file: String) throws -> Substring {
        let source = try Self.source(file)
        let marker = try #require(source.range(of: ".accessibilityIdentifier(\(identifier))"))
        let start = try #require(source[..<marker.lowerBound].range(of: #"\sButton[ (]"#, options: [.backwards, .regularExpression]))
        return source[start.lowerBound..<marker.upperBound]
    }

    @Test("取消用底部次要按鈕樣式(只看那一顆按鈕)", arguments: [
        ("AddHostGuideView.swift", "\"guide.trustCancel\""),
        ("AddHostGuideView.swift", "\"guide.trustTLSCancel\""),
        ("HostConnectionTestPage.swift", "\"hostTrust.tlsCancel\""),
        ("ConnectionProgressViews.swift", "identifier"),
        ("RelayPairingView.swift", "\"relayPairing.cancelIdentity\""),
    ])
    func usesBarSecondary(file: String, identifier: String) throws {
        let button = try Self.button(identifier, in: file)
        #expect(button.contains(".barSecondaryButton()"), "\(button)")
    }

    @Test("連線中與等核准的取消共用同一顆", arguments: [
        ("AddHostGuideView.swift", "guide.connectingCancel"),
        ("HostEditorView.swift", "hostEditor.connectingCancel"),
        ("HostConnectionTestPage.swift", "hostEditor.connectingCancel"),
        ("RelayPairingView.swift", "relayPairing.backToSetup"),
    ])
    func sharesTheCancelButton(file: String, identifier: String) throws {
        let source = try Self.source(file)
        #expect(source.contains("ConnectionCancelButton(identifier: \"\(identifier)\")"))
    }

    @Test("新增流程左上是 ✕,VoiceOver 念取消", arguments: ["RelaySetupView.swift", "HostEditorView.swift"])
    func additionUsesTheCloseIcon(file: String) throws {
        let source = try Self.source(file)
        #expect(source.contains("SheetCloseToolbar(title: \"Cancel\", identifier: \"connectionAddition.cancel\")"))
        #expect(!source.contains("ToolbarItem(placement: .cancellationAction)"))
    }
}
