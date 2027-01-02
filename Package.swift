// swift-tools-version: 6.2
// 依賴方向由 target 宣告強制(#89):
//   App → Features → AgentFeatures → Core
//   App → Features → SSH → Core;App → Demo → SSH、HTTPS(Demo 走主機服務協定,#775)
//   App → Features → HTTPS → Core
//   Features、小工具 extension → PurrdrDesign(無依賴;色值與配色規則,#1594)
// - 可攜核心(PurrdrCore、PurrdrSSH、PurrdrHTTPS、PurrdrDemo)不依賴任何 Apple 專屬 framework(ADR-0006),
//   `PortableCoreImportTests` 把關(CI 的 Android 交叉編譯已拿掉，見 ADR-0006 的更新)。
// - 上層功能(PurrdrAgentFeatures:Agent 列表、對話、Pane 終端機)只依賴核心的主機連線 HostConnection,
//   看不到主機通道 HostChannel(在 PurrdrSSH);SSH 專屬功能在 PurrdrFeatures。
// - Features 不依賴 Demo:畫面只透過核心與主機通道的介面拿資料，不知道背後是誰。
// 預設的 Swift Build 不擋「沒宣告依賴卻 import」,由 `ImportDirectionTests`(`swift test`,CI 也跑)讀這個檔比對每個 target 的
// 原始碼(#1674)。它只認字面值寫法;改成用變數或串接組出依賴清單時要一起改解析器。
import PackageDescription

/// warning 一律當 error(AGENTS.md 完成定義)。
///
/// 只在 macOS(`swift test`)套用：Xcode 建置 app 時會對 package target 加上 `-suppress-warnings`,
/// 跟 `-warnings-as-errors` 同時出現會直接建置失敗。iOS 才編譯的程式碼由 CI 在 package 根目錄
/// 另外跑一次 `xcodebuild build SWIFT_TREAT_WARNINGS_AS_ERRORS=YES` 把關。
let strictSettings: [SwiftSetting] = [.treatAllWarnings(as: .error, .when(platforms: [.macOS]))]

let package = Package(
    name: "Purrdr",
    // 加上 macOS 26,才能在 Mac 上直接跑 `swift test`(Observation 需要)。
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "PurrdrNotificationContent", targets: ["PurrdrNotificationContent"]),
        .library(name: "PurrdrDesign", targets: ["PurrdrDesign"]),
        .library(name: "PurrdrCore", targets: ["PurrdrCore"]),
        .library(name: "PurrdrSSH", targets: ["PurrdrSSH"]),
        .library(name: "PurrdrHTTPS", targets: ["PurrdrHTTPS"]),
        .library(name: "PurrdrDemo", targets: ["PurrdrDemo"]),
        .library(name: "PurrdrAgentFeatures", targets: ["PurrdrAgentFeatures"]),
        .library(name: "PurrdrFeatures", targets: ["PurrdrFeatures"]),
        .library(name: "PurrdrTestSupport", targets: ["PurrdrTestSupport"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.106.1"),
        // 0.14.1 起修正 CVE-2026-43798(GHSA-998x-vgvp-xwpc)。
        .package(url: "https://github.com/apple/swift-nio-ssh.git", from: "0.15.5"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.4.0"),
        // 終端機模擬器(MIT)。固定 1.x 的最新穩定版 1.21.0(1.99.x 是 2.0 前的破壞性系列，暫不採用;升級時 tests/PurrdrIOSTests/Package.swift 一起改):
        // - 1.12 起帶 Metal shader:Xcode 27 要先裝 Metal Toolchain(`xcodebuild -downloadComponent MetalToolchain`);
        // - 1.19 起帶 build-tool plugin(SwiftTermBuildInfoPlugin):命令列 xcodebuild 要加 `-skipPackagePluginValidation`。
        // 本機步驟見 README.md「開發」,CI 步驟見 .github/workflows/ci.yml。
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.21.0"),
        // 聊天內的數學式排版(#770;MIT,Core Text 原生,附帶約 6 MB 數學字型,使用者 2026-12-01 同意)。固定 1.7.3:
        // 1.8.0～1.8.2 會把行內的分數、∑、∫ 排成區塊大小,三次方根的次數也壓到根號(2027-01-02 逐張比對),所以不升。
        .package(url: "https://github.com/mgriebling/SwiftMath.git", exact: "1.7.3"),
    ],
    targets: [
        // 推播通知補主機名稱的規則與 App Group 對應表(#431):不依賴任何東西。Notification Service Extension 只連結它
        // (extension 記憶體上限約 24 MB,不能把整個 PurrdrCore 與 swift-nio 帶進去);Features、app 與測試明確 import 它(核心不轉出別的 module)。
        .target(
            name: "PurrdrNotificationContent",
            path: "src/PurrdrNotificationContent",
            swiftSettings: strictSettings
        ),
        // 色值與配色規則的單一表格(#1594):不依賴任何東西,app 的畫面與小工具 extension 都用得到。
        // 不是可攜核心的依賴:PurrdrCore、PurrdrDemo 等不得 import 它。
        .target(
            name: "PurrdrDesign",
            path: "src/PurrdrDesign",
            swiftSettings: strictSettings
        ),
        // 可攜核心：主機連線、herdr client、領域型別。只用 Foundation 與 swift-nio／swift-nio-ssh／swift-crypto。
        .target(
            name: "PurrdrCore",
            dependencies: [
                // 只用 NIOSSH 的私鑰型別(`SSHCredential`、OpenSSH 私鑰匯入);連線在 PurrdrSSH。
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                // 出口合規：只用系統加密(CryptoKit 介面;swift-crypto 在 Apple 平台就是轉呼叫 CryptoKit)。
                // 不加入 `_CryptoExtras` 或任何自寫的加密演算法，見 docs/launch/checklist.md。
                .product(name: "Crypto", package: "swift-crypto"),
                // App 識別(bundle id 衍生的字串、URL scheme),純值、無依賴(ADR-0035)。
                "PurrdrNotificationContent",
            ],
            path: "src/PurrdrCore",
            swiftSettings: strictSettings
        ),
        // 主機通道(HostChannel)與只有 SSH 連線方式才有的主機功能。可攜，限制同核心。
        .target(
            name: "PurrdrSSH",
            dependencies: [
                "PurrdrCore",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
            ],
            path: "src/PurrdrSSH",
            swiftSettings: strictSettings
        ),
        // 主機服務的主機連線與連線配對(ADR-0010、ADR-0018)。可攜，限制同核心;TLS 由系統的 URLSession 處理。
        // 傳輸 seam 的 adapter:HTTPS(WSS)與 SSH 橋接(exec 的 stdio 上跑 WebSocket;升級驗證用 swift-crypto 的 SHA-1)。
        .target(
            name: "PurrdrHTTPS",
            dependencies: ["PurrdrCore", "PurrdrNotificationContent", .product(name: "Crypto", package: "swift-crypto")],
            path: "src/PurrdrHTTPS",
            swiftSettings: strictSettings
        ),
        // Demo 主機：不連網路的主機通道實作。App Review 與 UI 測試都靠它，所以 Release 也會帶。
        .target(
            name: "PurrdrDemo",
            dependencies: ["PurrdrCore", "PurrdrSSH", "PurrdrHTTPS"],
            path: "src/PurrdrDemo",
            swiftSettings: strictSettings
        ),
        // 上層功能(Agent 列表、對話、Pane 終端機)的畫面 model:只經主機連線，看不到主機通道(不依賴 PurrdrSSH)。
        .target(
            name: "PurrdrAgentFeatures",
            dependencies: ["PurrdrCore", "PurrdrNotificationContent"],
            path: "src/PurrdrAgentFeatures",
            swiftSettings: strictSettings
        ),
        // SwiftUI 畫面、SSH 專屬功能(主機管理、登入 Shell、推播外掛、主題、資料夾…)與它們的 model。
        .target(
            name: "PurrdrFeatures",
            dependencies: [
                "PurrdrAgentFeatures", "PurrdrCore", "PurrdrDesign", "PurrdrNotificationContent", "PurrdrSSH", "PurrdrHTTPS",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "SwiftMath", package: "SwiftMath"),
            ],
            path: "src/PurrdrFeatures",
            // highlight.js(BSD-3-Clause)、pele(MIT,Mermaid 繪製)原樣放在 Resources 下,版本與來源見各資料夾的 SOURCE.md。
            // 第三方清單 Resources/ThirdParty/licenses.json 是 NOTICE 與設定頁授權頁的唯一來源(#802);新增資源資料夾要在這裡加 .copy,並登記到清單。
            // 中繼程式(Resources/relay)由 scripts/sync-purrdr-relay.sh 從 purrdr.server 建出,首次綁定時部署到會員的 Cloudflare 帳號(#1311)。
            resources: [.copy("Resources/highlightjs"), .copy("Resources/pele"), .copy("Resources/relay"), .copy("Resources/ThirdParty")],
            swiftSettings: strictSettings
        ),
        // 假主機與錄製回應：核心與畫面 model 的測試共用(Seam 1)。
        .target(
            name: "PurrdrTestSupport",
            dependencies: ["PurrdrCore", "PurrdrSSH", "PurrdrHTTPS", .product(name: "Crypto", package: "swift-crypto")],
            path: "tests/PurrdrTestSupport",
            resources: [.copy("Fixtures")],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "PurrdrCoreTests",
            dependencies: [
                "PurrdrCore", "PurrdrNotificationContent", "PurrdrSSH", "PurrdrHTTPS", "PurrdrDemo", "PurrdrAgentFeatures", "PurrdrTestSupport",
                // 流量守門(#168)跑主題、用量的 model。
                "PurrdrFeatures",
                // app icon 的綠與品牌色比對。
                "PurrdrDesign",
                // 測試用 SSH 伺服器(swift-nio-ssh server 角色)與假的主機服務(WebSocket／HTTP)。
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "Crypto", package: "swift-crypto"),
            ],
            path: "tests/PurrdrCoreTests",
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "PurrdrFeaturesTests",
            dependencies: [
                "PurrdrFeatures", "PurrdrDesign", "PurrdrAgentFeatures", "PurrdrCore", "PurrdrNotificationContent", "PurrdrSSH", "PurrdrHTTPS",
                // 其他來源聊天的用量測試以 Demo 主機走正式的主機服務路徑(#1712)。
                "PurrdrDemo", "PurrdrTestSupport",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "Crypto", package: "swift-crypto"),
            ],
            path: "tests/PurrdrFeaturesTests",
            swiftSettings: strictSettings
        ),
    ]
)
