import Foundation
import PurrdrCore

/// 假的 herdr 準備端(#1580):狀態依序回,最後一個一直回;`hold` 之後的下一次呼叫停住,直到 `releaseHeld`。
public actor FakeHerdrSetupHost: HerdrSetupHosting {
    public enum Operation: Sendable, Equatable { case status, start }

    public var support: Result<HerdrSetupSupport, any Error>
    private var statuses: [Result<HerdrSetupReport, any Error>]
    private var startResult: Result<HerdrSetupReport, any Error>
    private var holding: Operation?
    private var held: CheckedContinuation<Void, Never>?
    public private(set) var calls: [Operation] = []

    public init(
        support: HerdrSetupSupport = .init(system: .macOS, canSetUp: true, isReadOnly: false),
        statuses: [HerdrSetupReport] = [.init(.notReady(.notInstalled, .idle))],
        start: HerdrSetupReport = .init(.notReady(.notInstalled, .installing))
    ) {
        self.support = .success(support)
        self.statuses = statuses.map { .success($0) }
        startResult = .success(start)
    }

    public func setSupport(_ value: Result<HerdrSetupSupport, any Error>) { support = value }
    public func setStatuses(_ values: [Result<HerdrSetupReport, any Error>]) { statuses = values }
    public func setStart(_ value: Result<HerdrSetupReport, any Error>) { startResult = value }
    public func hold(_ operation: Operation) { holding = operation }
    public var isHolding: Bool { held != nil }

    public func releaseHeld() {
        held?.resume()
        held = nil
    }

    private func pause(_ operation: Operation) async {
        calls.append(operation)
        guard holding == operation else { return }
        holding = nil
        await withCheckedContinuation { held = $0 }
    }

    public func herdrSetupSupport() async throws -> HerdrSetupSupport { try support.get() }

    public func herdrSetupStatus() async throws -> HerdrSetupReport {
        let result = statuses.count > 1 ? statuses.removeFirst() : statuses[0]  // index:exempt 狀態腳本至少一筆,removeFirst 只在多於一筆時
        await pause(.status)
        return try result.get()
    }

    public func startHerdrSetup() async throws -> HerdrSetupReport {
        let result = startResult
        await pause(.start)
        return try result.get()
    }
}
