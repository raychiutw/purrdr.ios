import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 依更新頻道查主機服務新版(#883):stable 看 `releases/latest`,beta 看所有 Release 裡最新的一個(含 prerelease)。
@Suite("主機服務最新版本:依頻道(#883)")
struct HostServiceChannelReleasesTests {
    static let listPath = "/repos/raychiutw/purrdr.host/releases"
    static let latestPath = "/repos/raychiutw/purrdr.host/releases/latest"

    static func releases(_ github: HTTPStub) -> GitHubHostServiceReleases {
        GitHubHostServiceReleases(session: github.urlSession, apiBaseURL: github.baseURL)
    }

    static let list = """
        [{"tag_name":"v0.57.0","draft":false,"prerelease":false},
         {"tag_name":"host-service-v0.23.0-beta.2","draft":false,"prerelease":true},
         {"tag_name":"host-service-v0.23.0-beta.10","draft":false,"prerelease":true},
         {"tag_name":"host-service-v0.22.0","draft":false,"prerelease":false},
         {"tag_name":"host-service-v0.99.0","draft":true,"prerelease":false},
         {"tag_name":"host-service-vnext","draft":false,"prerelease":true}]
        """

    @Test("beta 頻道:取所有 Release 中版本最新的(beta.10 比 beta.2 新,略過草稿與非主機服務的 tag)")
    func betaTakesNewestIncludingPrerelease() async {
        let github = HTTPStub()
        github.on("GET", Self.listPath, .json(200, Self.list))

        #expect(await Self.releases(github).latestVersion(channel: .beta) == "0.23.0-beta.10")
    }

    @Test("beta 頻道:正式版比 beta 新時取正式版")
    func betaPrefersNewerStable() async {
        let github = HTTPStub()
        github.on(
            "GET", Self.listPath,
            .json(200, #"[{"tag_name":"host-service-v0.23.0-beta.2","prerelease":true},{"tag_name":"host-service-v0.23.0","prerelease":false}]"#))

        #expect(await Self.releases(github).latestVersion(channel: .beta) == "0.23.0")
    }

    @Test("stable 頻道仍只查 releases/latest,不碰 prerelease")
    func stableUsesLatest() async {
        let github = HTTPStub()
        github.on("GET", Self.latestPath, .json(200, #"{"tag_name": "host-service-v0.22.0"}"#))

        #expect(await Self.releases(github).latestVersion(channel: .stable) == "0.22.0")
        #expect(github.requests(to: Self.listPath).isEmpty)
    }

    @Test("兩個頻道的快取分開;beta 取不到時回 nil 且不快取")
    func cachesPerChannel() async {
        let github = HTTPStub()
        github.on("GET", Self.latestPath, .json(200, #"{"tag_name": "host-service-v0.22.0"}"#))
        github.on("GET", Self.listPath, .unreachable, .json(200, Self.list))
        let releases = Self.releases(github)

        #expect(await releases.latestVersion(channel: .stable) == "0.22.0")
        #expect(await releases.latestVersion(channel: .beta) == nil)
        #expect(await releases.latestVersion(channel: .beta) == "0.23.0-beta.10")
        #expect(await releases.latestVersion(channel: .beta) == "0.23.0-beta.10")
        #expect(github.requests(to: Self.listPath).count == 2)
        #expect(github.requests(to: Self.latestPath).count == 1)
    }

    @Test("提示更新的比較認得預發行:beta.2 到 beta.10 與 beta.2 到 0.23.0 要提示,最新 beta 比已裝的舊不提示")
    func offeredVersionHandlesPrerelease() {
        #expect(HostServiceUpdates.offeredVersion(installed: "0.23.0-beta.2", latest: "0.23.0-beta.10") == "0.23.0-beta.10")
        #expect(HostServiceUpdates.offeredVersion(installed: "0.23.0-beta.2", latest: "0.23.0") == "0.23.0")
        #expect(HostServiceUpdates.offeredVersion(installed: "0.23.0", latest: "0.23.0-beta.10") == nil)
        #expect(HostServiceUpdates.offeredVersion(installed: "0.23.0-beta.2", latest: "0.22.0") == nil)
    }
}
