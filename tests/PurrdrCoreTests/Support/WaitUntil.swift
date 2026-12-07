import Foundation
import PurrdrTestSupport
import Testing

/// 等到條件成立(上限 `asyncWaitLimit`;條件一成立就返回)。給背景進行中的串流與 task 用。
func waitUntil(_ condition: @Sendable () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    await pollWhile(interval: .milliseconds(10)) { !(await condition()) }
    if await condition() { return }
    Issue.record("等不到條件成立", sourceLocation: sourceLocation)
    throw CancellationError()
}
