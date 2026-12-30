import Foundation
import PurrdrCore

/// 假的 herdr 更新端(#1733):回應依序回,最後一個一直回;`calls` 是收到的要求。
public actor FakeHerdrUpdateHost: HerdrUpdating {
    public enum Operation: Sendable, Equatable { case check, status, start }

    private var advertised: Bool?
    private var readOnly: Bool
    private var checks: [Result<HerdrUpdateCheck, any Error>]
    private var statuses: [Result<HerdrUpdateProgress, any Error>]
    private var starts: [Result<HerdrUpdateProgress, any Error>]
    public private(set) var calls: [Operation] = []

    public init(
        advertised: Bool? = true, readOnly: Bool = false,
        check: HerdrUpdateCheck = .init(installedVersion: "0.9.3", runningVersion: "0.9.3", latestVersion: "0.9.6", updateAvailable: true, method: .byPurrdr),
        status: HerdrUpdateProgress = .init(.idle), start: HerdrUpdateProgress = .init(.updating, fromVersion: "0.9.3")
    ) {
        self.advertised = advertised
        self.readOnly = readOnly
        checks = [.success(check)]
        statuses = [.success(status)]
        starts = [.success(start)]
    }

    public func setChecks(_ values: [Result<HerdrUpdateCheck, any Error>]) { checks = values }
    public func setStatuses(_ values: [Result<HerdrUpdateProgress, any Error>]) { statuses = values }
    public func setStarts(_ values: [Result<HerdrUpdateProgress, any Error>]) { starts = values }
    public var startCount: Int { calls.filter { $0 == .start }.count }

    public func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { advertised }
    public func isReadOnlyDevice() async throws -> Bool { readOnly }

    private func next<T>(_ queue: inout [Result<T, any Error>]) throws -> T {
        let result = queue.count > 1 ? queue.removeFirst() : queue[0]  // index:exempt 腳本至少一筆,removeFirst 只在多於一筆時
        return try result.get()
    }

    public func herdrUpdateCheck() async throws -> HerdrUpdateCheck {
        calls.append(.check)
        return try next(&checks)
    }

    public func herdrUpdateStatus() async throws -> HerdrUpdateProgress {
        calls.append(.status)
        return try next(&statuses)
    }

    public func startHerdrUpdate() async throws -> HerdrUpdateProgress {
        calls.append(.start)
        return try next(&starts)
    }
}
