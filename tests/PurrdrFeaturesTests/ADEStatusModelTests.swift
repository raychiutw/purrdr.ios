import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

@MainActor
@Suite("ADE 狀態 model")
struct ADEStatusModelTests {
    /// 依序回覆;用完就一直回最後一個。
    private actor Host: ADEStatusReading {
        private var replies: [Result<ADEReport?, any Error>]
        init(_ replies: [Result<ADEReport?, any Error>]) { self.replies = replies }
        func readADEs() throws -> ADEReport? {
            try (replies.count > 1 ? replies.removeFirst() : replies.element(at: 0)).get()
        }
    }

    private static let missing = [ADEStatus(id: "nimbus", name: "Nimbus", state: .notInstalled)]
    private static let installed = [ADEStatus(id: "nimbus", name: "Nimbus", state: .notPaired, version: "1.4.324")]

    @Test("裝好之後不用離開畫面,下一次讀取就換成新的狀態與版本")
    func followsTheHost() async {
        let model = ADEStatusModel(
            host: Host([.success(ADEReport(ades: Self.missing, system: .linux)), .success(ADEReport(ades: Self.installed, system: .linux))]))
        #expect(model.content == .loading)

        await model.refresh()
        #expect(model.content == .loaded(Self.missing))
        #expect(model.system == .linux)

        await model.refresh()
        #expect(model.content == .loaded(Self.installed))
    }

    @Test("主機服務太舊:不猜,照舊顯示")
    func outdatedHostService() async {
        let model = ADEStatusModel(host: Host([.success(nil)]))
        await model.refresh()
        #expect(model.content == .unavailable)
    }

    @Test("讀不到:讀過的留著;一次都沒讀到就照舊顯示")
    func failures() async {
        let failure: Result<ADEReport?, any Error> = .failure(HostServiceError.unexpectedResponse)
        let read = ADEStatusModel(host: Host([.success(ADEReport(ades: Self.installed)), failure]))
        await read.refresh()
        await read.refresh()
        #expect(read.content == .loaded(Self.installed))

        let never = ADEStatusModel(host: Host([failure]))
        await never.refresh()
        #expect(never.content == .unavailable)
    }

    @Test("能不能下結論:沒讀過或只失敗過不行;舊主機與讀過的可以,重讀失敗另外記著")
    func conclusion() async {
        let failure: Result<ADEReport?, any Error> = .failure(HostServiceError.unexpectedResponse)
        let old = ADEStatusModel(host: Host([.success(nil)]))
        #expect(!old.hasConclusion)
        await old.refresh()
        #expect(old.hasConclusion && !old.lastReadFailed)

        let never = ADEStatusModel(host: Host([failure]))
        await never.refresh()
        #expect(!never.hasConclusion && never.lastReadFailed)

        let read = ADEStatusModel(host: Host([.success(ADEReport(ades: Self.installed)), failure]))
        await read.refresh()
        await read.refresh()
        #expect(read.hasConclusion && read.lastReadFailed)
    }

    @Test("主機沒回報系統時用這支手機記得的")
    func systemFallsBackToTheSavedOne() async {
        let model = ADEStatusModel(host: Host([.success(ADEReport(ades: []))]), savedSystem: .windows)
        await model.refresh()
        #expect(model.system == .windows)
    }

    @Test("認不得的值記診斷")
    func reportsUnrecognizedValues() async {
        var reported: [Set<InterpretationKind>] = []
        let model = ADEStatusModel(host: Host([.success(ADEReport(ades: [], hasUnrecognizedValue: true))]), reportUnknown: { reported.append($0) })
        await model.refresh()
        #expect(reported == [[.adeStatus]])
    }
}
