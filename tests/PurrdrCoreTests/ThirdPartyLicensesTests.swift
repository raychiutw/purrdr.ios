import Foundation
import PurrdrCore
import Testing

/// 第三方授權清單(#802):清單格式、NOTICE 產生、授權頁讀取,以及「清單 vs NOTICE」「資源 vs 清單」兩個守門。
///
/// 包進 app 的第三方套件與資源,唯一來源是 `src/PurrdrFeatures/Resources/ThirdParty/licenses.json`;`NOTICE` 與授權頁都由它產生。
/// 新增時的登記步驟:(1) 授權全文放 `Resources/<資料夾>/LICENSE`(SwiftPM 套件放 `Resources/ThirdParty/<id>.LICENSE`,
/// Apache-2.0 有 `NOTICE.txt` 的併進同一檔);(2) `licenses.json` 加一筆(SwiftPM 相依填 `pins` = `Package.resolved` 的 `identity`;
/// 不會編進 app 的寫進頂層 `excludedPins` 並附理由);(3) 新的 `Resources/` 子資料夾在 `Package.swift` 加 `.copy`;
/// (4) `UPDATE_NOTICE=1 swift test --filter ThirdPartyLicensesTests` 重新產生 `NOTICE` 一起提交。
/// 複製或改寫別人的程式碼也照樣登記,並在檔頭註明來源。
@Suite("第三方授權")
struct ThirdPartyLicensesTests {
    static let repoRoot = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let resourcesRoot = repoRoot.appending(path: "src/PurrdrFeatures/Resources")
    static let manifestFile = resourcesRoot.appending(path: ThirdPartyLicenseCatalog.manifestPath)
    static let noticeFile = repoRoot.appending(path: "NOTICE")
    /// Purrdr 自己的資源(不是第三方):授權清單本身與中繼程式(`relay/`,2.0.0 起不含任何第三方程式碼)。
    static let ownResources: Set<String> = ["ThirdParty", "relay"]

    static func json(_ packages: String) -> Data { Data("{\"packages\":[\(packages)]}".utf8) }

    static func package(id: String = "alpha", resources: String = "[]", licenseFile: String = "alpha/LICENSE") -> String {
        "{\"id\":\"\(id)\",\"name\":\"Alpha\",\"version\":\"1.2.3\",\"license\":\"MIT\",\"sourceURL\":\"https://example.com/alpha\","
            + "\"licenseFile\":\"\(licenseFile)\",\"resources\":\(resources)}"
    }

    static func repoManifest() throws -> ThirdPartyManifest {
        try ThirdPartyManifest(jsonData: Data(contentsOf: manifestFile))
    }

    static func repoLicenseText(_ package: ThirdPartyPackage) -> String {
        (try? String(contentsOf: resourcesRoot.appending(path: package.licenseFile), encoding: .utf8)) ?? ""
    }

    // MARK: 清單格式

    @Test("清單解析出每個欄位")
    func parsesFields() throws {
        let manifest = try ThirdPartyManifest(jsonData: Self.json(Self.package(resources: "[\"alpha\"]")))
        let alpha = try #require(manifest.packages.first)
        #expect(manifest.packages.count == 1)
        #expect(alpha.id == "alpha")
        #expect(alpha.name == "Alpha")
        #expect(alpha.version == "1.2.3")
        #expect(alpha.license == "MIT")
        #expect(alpha.sourceURL == "https://example.com/alpha")
        #expect(alpha.licenseFile == "alpha/LICENSE")
        #expect(alpha.resources == ["alpha"])
    }

    @Test("id 重複就拒絕")
    func rejectsDuplicateIDs() {
        let data = Self.json(Self.package() + "," + Self.package())
        #expect(throws: ThirdPartyManifestError.duplicateID("alpha")) { try ThirdPartyManifest(jsonData: data) }
    }

    @Test("必填欄位是空字串就拒絕")
    func rejectsEmptyField() {
        let data = Self.json(Self.package(licenseFile: ""))
        #expect(throws: ThirdPartyManifestError.emptyField(id: "alpha", field: "licenseFile")) { try ThirdPartyManifest(jsonData: data) }
    }

    @Test("不是清單格式就拒絕")
    func rejectsMalformedJSON() {
        #expect(throws: ThirdPartyManifestError.malformed) { try ThirdPartyManifest(jsonData: Data("nope".utf8)) }
    }

    // MARK: NOTICE 產生

    @Test("NOTICE 含每個套件的名稱、版本、授權、網址與授權全文")
    func noticeListsEveryPackage() throws {
        let manifest = try ThirdPartyManifest(jsonData: Self.json(Self.package() + "," + Self.package(id: "beta")))
        let notice = ThirdPartyNotice.render(packages: manifest.packages) { "TEXT-OF-\($0.id)" }
        #expect(notice.contains("Alpha 1.2.3"))
        #expect(notice.contains("MIT"))
        #expect(notice.contains("https://example.com/alpha"))
        #expect(notice.contains("TEXT-OF-alpha"))
        #expect(notice.contains("TEXT-OF-beta"))
        #expect(notice.hasSuffix("\n"))
    }

    @Test("NOTICE 依清單順序、同樣輸入同樣輸出")
    func noticeIsDeterministic() throws {
        let manifest = try ThirdPartyManifest(jsonData: Self.json(Self.package(id: "b") + "," + Self.package(id: "a")))
        let first = ThirdPartyNotice.render(packages: manifest.packages) { "TEXT-\($0.id)" }
        let second = ThirdPartyNotice.render(packages: manifest.packages) { "TEXT-\($0.id)" }
        #expect(first == second)
        let positionOfB = try #require(first.range(of: "TEXT-b"))
        let positionOfA = try #require(first.range(of: "TEXT-a"))
        #expect(positionOfB.lowerBound < positionOfA.lowerBound)
    }

    // MARK: 授權頁讀取

    @Test("授權頁讀出每個套件與授權全文")
    func catalogLoadsEntries() throws {
        let files: [String: Data] = [
            ThirdPartyLicenseCatalog.manifestPath: Self.json(Self.package()),
            "alpha/LICENSE": Data("MIT TEXT".utf8),
        ]
        let entries = try ThirdPartyLicenseCatalog.load { files[$0] }
        #expect(entries.map(\.package.id) == ["alpha"])
        #expect(entries.first?.text == "MIT TEXT")
    }

    @Test("授權全文讀不到就丟錯,不顯示空白授權")
    func catalogFailsWhenLicenseMissing() {
        let files: [String: Data] = [ThirdPartyLicenseCatalog.manifestPath: Self.json(Self.package())]
        #expect(throws: ThirdPartyManifestError.licenseFileMissing(id: "alpha", path: "alpha/LICENSE")) {
            try ThirdPartyLicenseCatalog.load { files[$0] }
        }
    }

    @Test("清單檔讀不到就丟錯")
    func catalogFailsWhenManifestMissing() {
        #expect(throws: ThirdPartyManifestError.manifestMissing) { try ThirdPartyLicenseCatalog.load { _ in nil } }
    }

    // MARK: 守門:真實的 repo

    @Test("守門:NOTICE 與清單產生的內容一致(UPDATE_NOTICE=1 重新產生)")
    func noticeMatchesManifest() throws {
        let manifest = try Self.repoManifest()
        let expected = ThirdPartyNotice.render(packages: manifest.packages, licenseText: Self.repoLicenseText)
        if ProcessInfo.processInfo.environment["UPDATE_NOTICE"] == "1" {
            try expected.write(to: Self.noticeFile, atomically: true, encoding: .utf8)
        }
        let actual = try String(contentsOf: Self.noticeFile, encoding: .utf8)
        #expect(actual == expected, "NOTICE 與清單不一致:改完 licenses.json 或授權檔後,執行 UPDATE_NOTICE=1 swift test --filter ThirdPartyLicensesTests 重新產生")
    }

    @Test("守門:清單裡的授權檔與資源資料夾都存在,且授權全文不是空的")
    func manifestPointsAtExistingFiles() throws {
        for package in try Self.repoManifest().packages {
            #expect(!Self.repoLicenseText(package).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(package.id) 的授權檔 \(package.licenseFile) 不存在或是空的")
            for resource in package.resources {
                #expect(FileManager.default.fileExists(atPath: Self.resourcesRoot.appending(path: resource).path), "\(package.id) 登記的資源 \(resource) 不存在")
            }
        }
    }

    @Test("守門:每個包進 app 的資源資料夾都登記在清單上")
    func everyBundledResourceIsListed() throws {
        let claimed = Set(try Self.repoManifest().packages.flatMap(\.resources))
        let entries = try FileManager.default.contentsOfDirectory(at: Self.resourcesRoot, includingPropertiesForKeys: nil)
        let bundled = entries.map(\.lastPathComponent).filter { !Self.ownResources.contains($0) && !$0.hasPrefix(".") }
        #expect(!bundled.isEmpty)
        for name in bundled {
            #expect(claimed.contains(name), "Resources/\(name) 沒有登記在 licenses.json:漏列第三方資源(登記方式見本檔檔頭)")
        }
    }

    @Test("守門:中繼程式是 Purrdr 自己的,不登記成第三方資源,資料夾也沒有第三方授權檔")
    func relayBundleIsOwnCode() throws {
        let claimed = Set(try Self.repoManifest().packages.flatMap(\.resources))
        #expect(!claimed.contains("relay"))
        #expect(!FileManager.default.fileExists(atPath: Self.resourcesRoot.appending(path: "relay/LICENSE").path))
        #expect(!FileManager.default.fileExists(atPath: Self.resourcesRoot.appending(path: "relay/SOURCE.md").path))
    }

    @Test("清單登記了 highlight.js")
    func listsHighlightJS() throws {
        let highlight = try #require(try Self.repoManifest().packages.first { $0.id == "highlightjs" })
        #expect(highlight.license == "BSD-3-Clause")
        #expect(highlight.resources == ["highlightjs"])
    }

    // MARK: SwiftPM 相依

    @Test("清單解析 pins 與排除的 pin")
    func parsesPinsAndExclusions() throws {
        let data = Data("""
        {"packages":[{"id":"nio","name":"NIO","version":"1","license":"Apache-2.0","sourceURL":"u","licenseFile":"f","resources":[],"pins":["swift-nio"]}],
         "excludedPins":[{"identity":"swift-argument-parser","reason":"只給命令列工具"}]}
        """.utf8)
        let manifest = try ThirdPartyManifest(jsonData: data)
        #expect(manifest.packages.first?.pins == ["swift-nio"])
        #expect(manifest.excludedPins == [ThirdPartyExcludedPin(identity: "swift-argument-parser", reason: "只給命令列工具")])
        #expect(manifest.coveredPinIdentities == ["swift-nio", "swift-argument-parser"])
    }

    @Test("排除的 pin 沒寫理由就拒絕")
    func rejectsExcludedPinWithoutReason() {
        let data = Data("""
        {"packages":[],"excludedPins":[{"identity":"swift-argument-parser","reason":" "}]}
        """.utf8)
        #expect(throws: ThirdPartyManifestError.emptyField(id: "swift-argument-parser", field: "excludedPins.reason")) {
            try ThirdPartyManifest(jsonData: data)
        }
    }

    @Test("沒被涵蓋的 pin 會被列出")
    func reportsUncoveredPins() throws {
        let manifest = try ThirdPartyManifest(jsonData: Data("""
        {"packages":[{"id":"nio","name":"NIO","version":"1","license":"Apache-2.0","sourceURL":"u","licenseFile":"f","resources":[],"pins":["swift-nio"]}],
         "excludedPins":[{"identity":"swift-argument-parser","reason":"r"}]}
        """.utf8))
        #expect(manifest.uncoveredPins(["swift-nio", "swift-crypto", "swift-argument-parser", "swift-atomics"]) == ["swift-atomics", "swift-crypto"])
    }

    @Test("Package.resolved 的 v3 與 v1 格式都讀得出識別字")
    func parsesResolvedFormats() throws {
        let v3 = Data(#"{"pins":[{"identity":"swift-nio","location":"x"},{"identity":"swiftterm","location":"y"}],"version":3}"#.utf8)
        let v1 = Data(#"{"object":{"pins":[{"package":"SwiftNIO","repositoryURL":"https://github.com/apple/swift-nio.git"}]},"version":1}"#.utf8)
        #expect(try SwiftPMPins.identities(inResolved: v3) == ["swift-nio", "swiftterm"])
        #expect(try SwiftPMPins.identities(inResolved: v1) == ["swift-nio"])
    }

    @Test("Package.swift 的直接相依識別字")
    func parsesDeclaredDependencies() {
        let source = """
        dependencies: [
            .package(url: "https://github.com/apple/swift-nio.git", from: "2.80.0"),
            // .package(url: "https://github.com/example/commented.git", from: "1.0.0"),
            .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.19.0"),
            .package(path: "../local"),
        ]
        """
        #expect(SwiftPMPins.declaredIdentities(inPackageSwift: source) == ["swift-nio", "swiftterm"])
    }

    @Test("守門:Package.swift 宣告的每個相依都登記在清單上")
    func everyDeclaredDependencyIsListed() throws {
        let source = try String(contentsOf: Self.repoRoot.appending(path: "Package.swift"), encoding: .utf8)
        let declared = SwiftPMPins.declaredIdentities(inPackageSwift: source)
        #expect(declared.contains("swift-nio"), "解析不到 Package.swift 的相依")
        let missing = try Self.repoManifest().uncoveredPins(declared)
        #expect(missing.isEmpty, "Package.swift 新增的相依 \(missing) 沒登記在 licenses.json(pins 欄位,或 excludedPins 附理由)")
    }

    @Test("守門:Package.resolved 的每個 pin 都登記在清單上(找得到檔案時)")
    func everyResolvedPinIsListed() throws {
        let candidates = [
            Self.repoRoot.appending(path: "Package.resolved"),
            Self.repoRoot.appending(path: "src/App/Purrdr.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"),
        ]
        let manifest = try Self.repoManifest()
        for file in candidates where FileManager.default.fileExists(atPath: file.path) {
            let pins = try SwiftPMPins.identities(inResolved: Data(contentsOf: file))
            #expect(!pins.isEmpty, "\(file.lastPathComponent) 讀不到任何 pin")
            let missing = manifest.uncoveredPins(pins)
            #expect(missing.isEmpty, "\(file.path) 的 pin \(missing) 沒登記在 licenses.json(pins 欄位,或 excludedPins 附理由)")
        }
    }

    @Test("守門:同一個 pin 不重複登記")
    func pinsAreUnique() throws {
        let pins = try Self.repoManifest().packages.flatMap(\.pins)
        #expect(Set(pins).count == pins.count)
    }
}
