import Foundation
import PurrdrCore
import PurrdrFeatures
import Testing

/// beta app 啟動時的主機服務檢查規則(#962):只有 beta 環境才查;beta 頻道的主機落後最新 beta 才提示。
@Suite("beta 主機服務檢查規則(#962)")
struct BetaHostServiceCheckTests {
    @Test("只有 beta 環境啟動時檢查")
    func onlyBetaChecks() {
        #expect(BetaHostServiceCheck.shouldCheck(app: .beta))
        #expect(!BetaHostServiceCheck.shouldCheck(app: .production))
    }

    struct Row: Sendable {
        let installed: String
        let channel: HostUpdateChannel?
        let latestBeta: String?
        let expected: String?
    }

    static let rows: [Row] = [
        Row(installed: "0.23.0-beta.1", channel: .beta, latestBeta: "0.23.0-beta.2", expected: "0.23.0-beta.2"),
        Row(installed: "0.23.0-beta.2", channel: .beta, latestBeta: "0.23.0-beta.10", expected: "0.23.0-beta.10"),
        Row(installed: "0.22.0", channel: .beta, latestBeta: "0.23.0-beta.1", expected: "0.23.0-beta.1"),
        Row(installed: "0.23.0-beta.2", channel: .beta, latestBeta: "0.23.0-beta.2", expected: nil),
        Row(installed: "0.23.0-beta.3", channel: .beta, latestBeta: "0.23.0-beta.2", expected: nil),
        Row(installed: "0.23.0", channel: .beta, latestBeta: "0.23.0-beta.2", expected: nil),
        Row(installed: "0.23.0-beta.1", channel: .stable, latestBeta: "0.23.0-beta.2", expected: nil),
        Row(installed: "0.23.0-beta.1", channel: nil, latestBeta: "0.23.0-beta.2", expected: nil),
        Row(installed: "0.23.0-beta.1", channel: .beta, latestBeta: nil, expected: nil),
        Row(installed: "garbage", channel: .beta, latestBeta: "0.23.0-beta.2", expected: nil),
        Row(installed: "0.23.0-beta.1", channel: .beta, latestBeta: "garbage", expected: nil),
    ]

    @Test("提示哪個版本:只有 beta 頻道的主機落後最新 beta 才提示", arguments: rows)
    func offeredVersion(row: Row) {
        let offered = BetaHostServiceCheck.offeredVersion(installed: row.installed, channel: row.channel, latestBeta: row.latestBeta)
        #expect(offered == row.expected)
    }
}
