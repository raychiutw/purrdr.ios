import Foundation
import PurrdrTestSupport
import Testing

/// 守門(ADR-0035、#1320):程式碼不得再寫死 bundle id 與 App Group,一律經 `AppIdentity` 衍生。
/// 例外:App Store 商品 id(`Subscription.swift`、UI 測試替身,商品 id 不隨 bundle id 變)與 `AppIdentity.swift` 本身。
@Suite("App 識別守門")
struct AppIdentityGuardTests {
    static let exempt: Set<String> = [
        "AppIdentity.swift", "Subscription.swift", "UITestingPlusStore.swift", "UITestingBackendTransport.swift",
        "UITestingEnvironment.swift", "HostServiceProtocol.swift",
    ]

    @Test("src 的 Swift 程式碼(註解除外)沒有寫死 com.raychiu.purrdr 或 group.com.raychiu.purrdr")
    func noHardCodedBundleIdentifiers() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = FileManager.default.enumerator(at: root.appending(path: "src"), includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && !Self.exempt.contains($0.lastPathComponent) } ?? []
        var violations: [String] = []
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.containsBytes("com.raychiu.purrdr") else { continue }
            for (index, line) in source.byteLines.enumerated() where line.containsBytes("com.raychiu.purrdr") {
                let code = line.split(separator: "//", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
                if code.contains("com.raychiu.purrdr") { violations.append("\(file.lastPathComponent):\(index + 1)") }
            }
        }
        #expect(!files.isEmpty)
        #expect(violations.isEmpty, "寫死的 bundle id(改用 AppIdentity):\(violations)")
    }
}
