import Foundation
import PurrdrCore

/// 最新的主機服務版本從哪裡來(#362)。取不到時回 `nil`,呼叫端就不提示更新(不誤報)。
public protocol HostServiceReleaseSource: Sendable {
    /// stable 頻道的最新版本(`releases/latest`)。
    func latestVersion() async -> String?
    /// 依更新頻道(#883):stable 同 `latestVersion()`,beta 是所有 Release(含預發行)中最新的。
    func latestVersion(channel: HostUpdateChannel) async -> String?
}

extension HostServiceReleaseSource {
    /// 沒有分頻道的來源(固定值、測試替身)兩個頻道給同一個版本。
    public func latestVersion(channel: HostUpdateChannel) async -> String? { await latestVersion() }
}

/// 固定的最新版本：測試與 UI 測試用(不連網路)。`nil` 是取不到。
public struct FixedHostServiceReleases: HostServiceReleaseSource {
    /// UI 測試的最新版本(只是測試用的數字，跟實際發行的版本無關)。
    public static let uiTestingLatestVersion = "1.0.0"
    /// UI 測試：最新版是 `uiTestingLatestVersion`。
    public static let uiTesting = FixedHostServiceReleases(uiTestingLatestVersion)
    /// UI 測試的舊主機(`-demoOutdatedHostService`):比更新後的版本(1.0.1)還新,更新後仍有一個可以不再提醒的新版。
    public static let uiTestingAfterUpdate = FixedHostServiceReleases("1.0.2")

    public let latest: String?

    public init(_ latest: String?) {
        self.latest = latest
    }

    public func latestVersion() async -> String? { latest }
}

/// 從 raychiutw/purrdr.host 的最新 GitHub Release 取得(公開 repo,不需要權杖)。
///
/// 主機服務每次發版，app 不用改版號或重新包版就知道有新版。Release 的 tag 是 `host-service-v<版本>`。
/// 取得的版本快取 `cacheDuration`(未帶權杖的 GitHub API 每個 IP 每小時 60 次;以單調時鐘計時，不受改系統時間影響);
/// 失敗不快取，下次再試。同時查只送一個請求。
public actor GitHubHostServiceReleases: HostServiceReleaseSource {
    static let repository = "raychiutw/purrdr.host"
    static let tagPrefix = "host-service-v"

    private let session: URLSession
    private let apiBaseURL: URL
    private let cacheDuration: Duration
    private let clock = ContinuousClock()
    private var cached: [HostUpdateChannel: (version: String, fetchedAt: ContinuousClock.Instant)] = [:]
    private var inFlight: [HostUpdateChannel: Task<String?, Never>] = [:]

    public init(
        session: URLSession = .shared, apiBaseURL: URL = URL(string: "https://api.github.com")!, cacheDuration: Duration = .seconds(6 * 60 * 60)
    ) {
        self.session = session
        self.apiBaseURL = apiBaseURL
        self.cacheDuration = cacheDuration
    }

    public func latestVersion() async -> String? { await latestVersion(channel: .stable) }

    public func latestVersion(channel: HostUpdateChannel) async -> String? {
        if let entry = cached[channel], entry.fetchedAt.duration(to: clock.now) < cacheDuration { return entry.version }
        if let inFlight = inFlight[channel] { return await inFlight.value }
        let (session, apiBaseURL) = (session, apiBaseURL)
        let task = Task { await Self.fetch(session: session, apiBaseURL: apiBaseURL, channel: channel) }
        inFlight[channel] = task
        let version = await task.value
        inFlight[channel] = nil
        if let version { cached[channel] = (version, clock.now) }
        return version
    }

    private static func fetch(session: URLSession, apiBaseURL: URL, channel: HostUpdateChannel) async -> String? {
        switch channel {
        case .stable: await fetchStable(session: session, apiBaseURL: apiBaseURL)
        case .beta: await fetchNewest(session: session, apiBaseURL: apiBaseURL)
        }
    }

    private static func request(_ path: String, apiBaseURL: URL) -> URLRequest {
        var request = URLRequest(url: apiBaseURL.appending(path: path))
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        return request
    }

    private static func version(fromTag tag: String) -> String? {
        guard tag.hasPrefix(tagPrefix) else { return nil }
        let version = String(tag.dropFirst(tagPrefix.count))
        return HostServiceVersion(version) == nil ? nil : version
    }

    private static func fetchStable(session: URLSession, apiBaseURL: URL) async -> String? {
        guard let (data, response) = try? await session.data(for: request("repos/\(repository)/releases/latest", apiBaseURL: apiBaseURL)),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let release = try? JSONDecoder().decode(Release.self, from: data)
        else { return nil }
        return version(fromTag: release.tagName)
    }

    /// beta 頻道:所有 Release(含預發行)裡版本最新的主機服務 tag;略過草稿與別的產品的 tag(例如 app 的 `v0.57.0`)。
    private static func fetchNewest(session: URLSession, apiBaseURL: URL) async -> String? {
        guard let (data, response) = try? await session.data(for: request("repos/\(repository)/releases", apiBaseURL: apiBaseURL)),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let releases = try? JSONDecoder().decode([Release].self, from: data)
        else { return nil }
        var newest: (text: String, version: HostServiceVersion)?
        for release in releases where release.draft != true {
            guard let text = version(fromTag: release.tagName), let parsed = HostServiceVersion(text) else { continue }
            if newest == nil || newest!.version.precedes(parsed) { newest = (text, parsed) }
        }
        return newest?.text
    }

    private struct Release: Decodable {
        let tagName: String
        let draft: Bool?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case draft
        }
    }
}
