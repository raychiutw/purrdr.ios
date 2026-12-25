import Foundation
import PurrdrTestSupport
import Testing

/// 依賴方向(#89、#1674):每個 target 只能 import 自己在 `Package.swift` 宣告的直接依賴與系統 module。
/// 預設的 Swift Build 不擋沒宣告的 import(實測照樣建置成功),這個測試(`swift test`,CI 也跑)是守門。
/// 範圍是根目錄 package 的所有 target(含測試 target);`tests/PurrdrIOSTests` 與 Xcode 專案不在內。
@Suite("依賴方向")
struct ImportDirectionTests {
    static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static func manifestTargets() throws -> [ImportDirection.Target] {
        try ImportDirection.targets(inManifest: String(contentsOf: root.appending(path: "Package.swift"), encoding: .utf8))
    }

    @Test("每個 target 只 import 宣告過的直接依賴")
    func targetsImportOnlyDeclaredDependencies() throws {
        let targets = try Self.manifestTargets()
        #expect(!targets.isEmpty, "Package.swift 沒讀到任何 target")
        var violations: [ImportDirection.Violation] = []
        for target in targets {
            let links = try ImportDirection.symlinkedDirectories(under: Self.root.appending(path: target.path))
            #expect(links.isEmpty, "\(target.path) 底下有掃不到的符號連結資料夾:\(links)")
            let sources = try SourceTree.swiftSources(under: Self.root.appending(path: target.path))
            #expect(!sources.isEmpty, "\(target.path) 沒有掃到任何原始碼,路徑可能錯了")
            for source in sources {
                let path = source.url.standardizedFileURL.path
                let file = path.range(of: "/\(target.path)/").map { String(path[$0.lowerBound...].dropFirst()) } ?? path
                violations += try ImportDirection.violations(of: target, file: file, source: source.text)
            }
        }
        let report = violations.map(\.description).sorted().joined(separator: "\n")
        #expect(violations.isEmpty, "越界的 import:\n\(report)")
    }

    @Test("系統 module 清單沒有混入本專案的 target 或宣告過的套件產品")
    func systemModulesContainNoPackageModules() throws {
        let targets = try Self.manifestTargets()
        let packageModules = Set(targets.map(\.name)).union(targets.flatMap(\.dependencies))
        #expect(ImportDirection.systemModules.isDisjoint(with: packageModules))
    }

    @Test("讀 Package.swift 的 target 與直接依賴")
    func readsTargetsFromManifest() throws {
        let manifest = """
            let package = Package(
                name: "Sample", platforms: [.iOS(.v26)],
                products: [.library(name: "Core", targets: ["Core"])],
                dependencies: [.package(url: "https://example.com/x.git", "4.0.0"..<"5.0.0")],
                targets: [
                    // .target(name: "Commented", path: "no"),
                    .target(name: "Core", path: "src/Core", resources: [.copy("A")], swiftSettings: strictSettings),
                    .testTarget(
                        name: "CoreTests",
                        dependencies: [
                            "Core", /* "Ghost", */
                            .product(name: "NIOCore", package: "swift-nio"),
                            .target(name: "Support", condition: .when(platforms: [.macOS])),
                            .byName(name: "Other"),
                        ],
                        path: "tests/CoreTests"
                    ),
                ]
            )
            """
        #expect(try ImportDirection.targets(inManifest: manifest) == [
            .init(name: "Core", path: "src/Core", dependencies: []),
            .init(name: "CoreTests", path: "tests/CoreTests", dependencies: ["Core", "NIOCore", "Support", "Other"]),
        ])
    }

    @Test("看不懂的宣告寫法丟錯,不默默當作沒有依賴", arguments: [
        #"targets: [.target(name: "A", dependencies: shared, path: "a")]"#,
        #"targets: [.target(name: "A", dependencies: ["B"] + shared, path: "a")]"#,
        #"targets: [.target(name: "A", dependencies: [shared], path: "a")]"#,
        #"targets: [.target(name: "A")]"#,
        #"targets: [.binaryTarget(name: "A", path: "a")]"#,
        #"targets: makeTargets()"#,
    ])
    func unsupportedManifestFormsThrow(_ targets: String) {
        #expect(throws: ImportDirection.Unsupported.self) {
            try ImportDirection.targets(inManifest: "Package(name: \"S\", \(targets))")
        }
    }

    @Test("認得各種 import 寫法", arguments: [
        ("import Demo", ["Demo"]),
        ("@testable import Demo", ["Demo"]),
        ("@preconcurrency import Demo", ["Demo"]),
        ("@_exported import Demo", ["Demo"]),
        ("@_spi(Internal) @testable import Demo", ["Demo"]),
        ("@preconcurrency\nimport Demo", ["Demo"]),
        ("public import Demo", ["Demo"]),
        ("import struct Demo.Host", ["Demo"]),
        ("import Demo.Sub // 說明", ["Demo"]),
        ("import A; import B", ["A", "B"]),
        ("#if os(iOS)\n    import Demo\n#else\n    import Other\n#endif", ["Demo", "Other"]),
        ("// import Demo", []),
        ("// a; import Demo", []),
        ("let s = \"a; import Demo\"", []),
        ("/* a /* 巢狀 */\nimport Demo\n*/\nimport Other", ["Other"]),
        ("let s = \"\"\"\n    import Demo\n    \"\"\"\nimport Other", ["Other"]),
        ("let s = #\"\"\"\n    \"\"\"\n    import Demo\n    \"\"\"#\nimport Other", ["Other"]),
        ("let s = \"\\(f(\"/*\"))\"\nimport Demo\nlet t = \"\"\"\n\"\"\"", ["Demo"]),
        ("let important = 1\nfunc importData() {}", []),
    ])
    func readsImportDeclarations(_ source: String, _ modules: [String]) throws {
        #expect(try ImportDirection.imports(in: source).map(\.module) == modules)
    }

    @Test("沒有結束的註解或字串丟錯,不默默略過後面的 import", arguments: [
        "/* 沒有結束\nimport Demo", "let s = \"\"\"\nimport Demo",
    ])
    func unterminatedCommentOrStringThrows(_ source: String) {
        #expect(throws: ImportDirection.Unsupported.self) { try ImportDirection.imports(in: source) }
    }

    @Test("import 和 module 名分行寫時丟錯,不默默放行", arguments: [
        "import\nDemo", "@testable import\n    Demo", "import struct\nDemo.Host", "import // 說明\nDemo",
        "import /* 說明 */\nDemo",
    ])
    func importSplitAcrossLinesThrows(_ source: String) {
        #expect(throws: ImportDirection.Unsupported.self) { try ImportDirection.imports(in: source) }
    }

    @Test("Package(…) 之後又改 targets 時丟錯,不只讀字面值那份", arguments: [
        #"package.targets.append(.target(name: "B", path: "b"))"#,
        #"package.targets += [.target(name: "B", path: "b")]"#,
        #"package.targets[0].dependencies.append("B")"#,  // index:exempt 測試資料裡的 manifest 原始碼
        #"for target in package.targets { target.dependencies += ["B"] }"#,
    ])
    func laterTargetMutationThrows(_ statement: String) {
        let manifest = "let package = Package(name: \"S\", targets: [.target(name: \"A\", path: \"a\")])\n\(statement)"
        let error = #expect(throws: ImportDirection.Unsupported.self) { try ImportDirection.targets(inManifest: manifest) }
        #expect(error?.description.contains("又存取 .targets") == true, "要指出原因,不能只是剛好看不懂")
    }

    @Test("Package.swift 用了會切錯字詞的寫法時丟錯", arguments: [
        #"/* a /* 巢狀 */ 還在註解裡 */"#, "/* 沒有結束", #"let s = "a\"b""#, "let s = \"\"\"\na\n\"\"\"",
    ])
    func manifestTokensThatWouldBeMisreadThrow(_ line: String) {
        let manifest = "\(line)\nlet package = Package(name: \"S\", targets: [.target(name: \"A\", path: \"a\")])"
        let error = #expect(throws: ImportDirection.Unsupported.self) { try ImportDirection.targets(inManifest: manifest) }
        #expect(error?.description.contains("Package.swift 只支援") == true, "要指出原因,不能只是剛好看不懂")
    }

    @Test("掃描不到的符號連結資料夾要回報;符號連結的檔案照常掃", arguments: [
        ("Nested/Linked", true, ["Nested/Linked"]),
        ("Linked.swift", false, [String]()),
    ])
    func reportsSymlinkedDirectories(_ link: String, _ linksDirectory: Bool, _ expected: [String]) throws {
        let manager = FileManager.default
        let base = manager.temporaryDirectory.appending(path: "import-direction-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: base) }
        let target = base.appending(path: "target")
        let outside = base.appending(path: "outside")
        try manager.createDirectory(at: target.appending(path: "Nested"), withIntermediateDirectories: true)
        try manager.createDirectory(at: outside, withIntermediateDirectories: true)
        try "import Demo".write(to: outside.appending(path: "A.swift"), atomically: true, encoding: .utf8)
        let destination = linksDirectory ? outside : outside.appending(path: "A.swift")
        try manager.createSymbolicLink(at: target.appending(path: link), withDestinationURL: destination)

        #expect(try ImportDirection.symlinkedDirectories(under: target) == expected)
        if !linksDirectory {
            #expect(try SourceTree.swiftSources(under: target).map(\.text) == ["import Demo"])
        }
    }

    @Test("只放行自己、直接依賴與系統 module;訊息寫明檔案、target 與缺少的依賴")
    func reportsUndeclaredImports() throws {
        let target = ImportDirection.Target(name: "Features", path: "src/Features", dependencies: ["SSH"])
        // Core 是 SSH 的依賴(間接),Demo 是沒宣告的 target,CryptoExtras 是沒宣告的外部套件。
        let source = "import Foundation\n@testable import Features\nimport SSH\nimport Core\nimport Demo\nimport CryptoExtras"
        let violations = try ImportDirection.violations(of: target, file: "src/Features/A.swift", source: source)
        #expect(violations.map(\.module) == ["Core", "Demo", "CryptoExtras"])
        #expect(violations.first?.description
            == "src/Features/A.swift:4 target Features import Core,但 Package.swift 沒有宣告這個直接依賴")
    }
}
