import Foundation
import PurrdrFeatures
import Testing

/// 中繼連線發現會員沒開通時(#980、#1047):訊號從背景執行緒丟到主執行緒的處理(組合根接到 `member.reportRelayNotEnabled()`)。
@Suite("中繼模式:未開通訊號")
struct RelayNotEnabledReporterTests {
    @MainActor
    final class Counter {
        var count = 0
    }

    @Test("report 會在主執行緒呼叫接上的處理")
    @MainActor
    func reportReachesTheMainActorHandler() async {
        let reporter = RelayNotEnabledReporter()
        let counter = Counter()
        reporter.handler = { counter.count += 1 }

        reporter.report()
        reporter.report()

        for _ in 0..<200 where counter.count < 2 { await Task.yield() }
        #expect(counter.count == 2)
    }

    @Test("還沒接上處理時 report 不做事、不當掉")
    func reportWithoutHandlerIsHarmless() {
        RelayNotEnabledReporter().report()
    }
}
