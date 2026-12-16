import Foundation
import Testing

/// #1379 J3:同一組連線的驗證行為與備援開關無關。連線的建立(`HostAdapters.swift`)不得讀 `automaticFailover`。
@Suite("連線方式各自獨立(守門)")
struct IndependentConnectionsGuardTests {
    @Test("建立連線的程式不看備援開關:驗證行為不隨開關改變(J3)")
    func connectionSetupIgnoresFailoverSwitch() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appending(path: "src/PurrdrFeatures/HostAdapters.swift"), encoding: .utf8)
        let code = source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        #expect(!code.contains("automaticFailover"))
    }
}
