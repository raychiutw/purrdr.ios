import Foundation
import PurrdrCore
@testable import PurrdrSSH
import Testing

/// #656 點進聊天的讀取量依網路類型調整:限額(行數、位元組、補讀頁數)與它帶進各條路的指令參數。
@Suite("對話紀錄讀取限額(依網路類型)")
struct TranscriptReadLimitsTests {
    static let location = TranscriptLocation(locator: .claude, reference: .id("0000c1a0-0000-4000-8000-000000000001"), cwd: "/Users/demo/p")

    @Test("開啟讀 300 行;Wi-Fi 上限 512 KiB,行動網路 256 KiB;補讀最多 1 頁")
    func limitsPerNetwork() {
        let wifi = TranscriptReadLimits.limits(for: .wifi)
        #expect(wifi.openLines == 300)
        #expect(wifi.maxBytes == 524_288)
        #expect(wifi.emptyWindowBackfillPages == 1)
        let cellular = TranscriptReadLimits.limits(for: .cellular)
        #expect(cellular.openLines == 300)
        #expect(cellular.maxBytes == 262_144)
        #expect(cellular.emptyWindowBackfillPages == 1)
    }

    @Test("未知網路與其他網路用保守值(行動網路的量)")
    func unknownNetworkIsConservative() {
        #expect(TranscriptReadLimits.limits(for: nil) == .limits(for: .cellular))
        #expect(TranscriptReadLimits.limits(for: .other) == .limits(for: .cellular))
        #expect(TranscriptReadLimits.conservative == .limits(for: .cellular))
    }
}
