import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 聊天檔案卡片「在檔案中顯示」(#1142、spec #1131 故事 29):顯示條件與要推入的資料夾路徑鏈。
@Suite("在檔案中顯示:顯示條件")
struct RevealInFilesRuleTests {
    private static let home = HostFilesRoot(path: "/Users/demo", isDefault: true)
    private static let extra = HostFilesRoot(path: "/srv/data", isDefault: false)

    private static func routes(_ path: String, roots: [HostFilesRoot]? = [home], gate: FileManagementGate.State = .available) -> [String]? {
        RevealInFilesRule.folderRoutes(forFile: path, roots: roots, gate: gate)
    }

    @Test("預設根目錄底下:路徑鏈從根目錄的下一層到檔案所在的資料夾")
    func insideDefaultRoot() {
        #expect(Self.routes("/Users/demo/ledger/Sources/a.swift") == ["/Users/demo/ledger", "/Users/demo/ledger/Sources"])
    }

    @Test("檔案就在預設根目錄最上層:留在檔案 tab 第一層(空路徑鏈)")
    func atDefaultRootTop() {
        #expect(Self.routes("/Users/demo/README.md") == [])
    }

    @Test("其他根目錄:路徑鏈從那個根目錄自己開始(返回回到家目錄那層)")
    func extraRoot() {
        let roots = [Self.home, Self.extra]
        #expect(Self.routes("/srv/data/a/b.txt", roots: roots) == ["/srv/data", "/srv/data/a"])
        #expect(Self.routes("/srv/data/b.txt", roots: roots) == ["/srv/data"])
    }

    @Test("不在任何允許的根目錄內:不顯示;整段比對,前綴相同的兄弟資料夾不算")
    func outsideRoots() {
        #expect(Self.routes("/etc/hosts") == nil)
        #expect(Self.routes("/Users/demo2/a.txt") == nil)
    }

    @Test("根目錄互相包含:取最深的")
    func nestedRoots() {
        let nested = HostFilesRoot(path: "/Users/demo/ledger", isDefault: false)
        #expect(Self.routes("/Users/demo/ledger/x/a.txt", roots: [Self.home, nested]) == ["/Users/demo/ledger", "/Users/demo/ledger/x"])
    }

    @Test("閘門不是可用(檢查中、要更新主機服務、開關沒開、離線):不顯示")
    func gateNotAvailable() {
        let path = "/Users/demo/ledger/a.txt"
        for state: FileManagementGate.State in [.checking, .needsNewerHostService(installedVersion: "0.19.0"), .switchedOff, .offline] {
            #expect(Self.routes(path, gate: state) == nil, "\(state)")
        }
    }

    @Test("還沒讀到允許的根目錄、或不是絕對路徑:不顯示")
    func unknownRootsOrRelative() {
        #expect(Self.routes("/Users/demo/a.txt", roots: nil) == nil)
        #expect(Self.routes("ledger/a.txt") == nil)
    }

    @Test("Windows 磁碟機路徑:不分大小寫比對")
    func windowsPaths() {
        let roots = [HostFilesRoot(path: "C:\\Users\\Demo", isDefault: true)]
        #expect(Self.routes("c:\\users\\demo\\ledger\\a.txt", roots: roots) == ["c:\\users\\demo\\ledger"])
        #expect(Self.routes("D:\\x\\a.txt", roots: roots) == nil)
    }
}

@MainActor
@Suite("在檔案中顯示:資料來源")
struct RevealInFilesSourceTests {
    private static func gate(features: [String], isSwitchedOn: @escaping @MainActor () -> Bool = { true }) -> FileManagementGate {
        FileManagementGate(reader: InMemoryHostService(features: features).connection(), isSwitchedOn: isSwitchedOn)
    }

    @Test("閘門可用:prepare 之後讀到根目錄,算得出路徑鏈")
    func available() async {
        let source = RevealInFilesSource(gate: Self.gate(features: ["file_management"]), reader: FakeHostFileManagement())
        #expect(source.folderRoutes(forFile: "/Users/demo/ledger/a.txt") == nil, "還沒讀到前不顯示")
        await source.prepare()
        #expect(source.folderRoutes(forFile: "/Users/demo/ledger/a.txt") == ["/Users/demo/ledger"])
    }

    @Test("開關沒開:prepare 不讀根目錄、不顯示")
    func switchedOff() async {
        let fake = FakeHostFileManagement()
        let source = RevealInFilesSource(gate: Self.gate(features: ["file_management"], isSwitchedOn: { false }), reader: fake)
        await source.prepare()
        #expect(source.roots == nil)
        #expect(source.folderRoutes(forFile: "/Users/demo/a.txt") == nil)
    }

    @Test("主機服務沒宣告檔案管理:不顯示")
    func unsupported() async {
        let source = RevealInFilesSource(gate: Self.gate(features: []), reader: FakeHostFileManagement())
        await source.prepare()
        #expect(source.folderRoutes(forFile: "/Users/demo/a.txt") == nil)
    }

    @Test("讀不到根目錄:不顯示,下次 prepare 再試")
    func rootsFailureRetries() async {
        let fake = FakeHostFileManagement()
        fake.failRoots(with: HostFileManagementError.outOfScope)
        let source = RevealInFilesSource(gate: Self.gate(features: ["file_management"]), reader: fake)
        await source.prepare()
        #expect(source.roots == nil)
        fake.failRoots(with: nil)
        await source.prepare()
        #expect(source.folderRoutes(forFile: "/Users/demo/a.txt") == [])
    }

    @Test("沒有主機服務連線:不顯示")
    func noReader() async {
        let source = RevealInFilesSource(gate: FileManagementGate(reader: nil), reader: nil)
        await source.prepare()
        #expect(source.folderRoutes(forFile: "/Users/demo/a.txt") == nil)
    }
}
