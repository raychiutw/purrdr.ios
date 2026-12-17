import Testing

@testable import PurrdrCore

@Suite("主機宣告的能力:合併規則")
struct AdvertisedCapabilitiesTests {
    @Test("讀不到(nil)保留舊值,讀到就更新", arguments: [
        (old: Bool?.none, new: Bool?.none, expected: Bool?.none),
        (old: Bool?.none, new: Bool?.some(true), expected: Bool?.some(true)),
        (old: Bool?.none, new: Bool?.some(false), expected: Bool?.some(false)),
        (old: Bool?.some(true), new: Bool?.none, expected: Bool?.some(true)),
        (old: Bool?.some(false), new: Bool?.none, expected: Bool?.some(false)),
        (old: Bool?.some(true), new: Bool?.some(false), expected: Bool?.some(false)),
        (old: Bool?.some(false), new: Bool?.some(true), expected: Bool?.some(true)),
    ])
    func mergeRules(old: Bool?, new: Bool?, expected: Bool?) {
        let start = AdvertisedCapabilities().merging([.agentRequests: old])
        let merged = start.merging([.agentRequests: new])
        #expect(merged[.agentRequests] == expected)
    }

    @Test("只合併有讀的那幾項,其他項目不動")
    func untouchedFeaturesStay() {
        let start = AdvertisedCapabilities().merging([.agentRequests: true, .denyReason: false])
        let merged = start.merging([.agentRequests: nil, .agentQuestions: true])
        #expect(merged[.agentRequests] == true)
        #expect(merged[.denyReason] == false)
        #expect(merged[.agentQuestions] == true)
        #expect(merged[.screenRequests] == nil)
    }
}
