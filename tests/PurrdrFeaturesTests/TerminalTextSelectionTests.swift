import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 終端機「選取文字」的文字來源(#896):認得重播(歷史在本機 buffer)取本機 buffer,不認得退回主機 `pane.read`。
@MainActor
@Suite("終端機選取文字:文字來源")
struct TerminalTextSelectionTests {
    typealias Rig = PaneTerminalLocalScrollTests.Rig
    typealias Base = PaneTerminalModelTests

    /// 測試用的來源:記錄主機讀取次數。
    @MainActor
    final class StubSource: TerminalTextSelecting {
        var textSource: TerminalTextSource
        var hostText = "host-text"
        var hostFailure: (any Error)?
        private(set) var hostReads = 0

        init(_ source: TerminalTextSource) { textSource = source }

        func readHostText() async throws -> String {
            hostReads += 1
            if let hostFailure { throw hostFailure }
            return hostText
        }
    }

    struct Boom: Error {}

    @Test("本機 buffer 文字只修剪結尾的空白列,不動中間的空行與有字的列")
    func trimsOnlyTrailingBlankLines() {
        let trim = TerminalBufferText.trimmingTrailingBlankLines
        #expect(trim("a\nb\n   \n\n  ") == "a\nb")
        #expect(trim("a\n\nb\n") == "a\n\nb")
        #expect(trim("a  \nb  ") == "a  \nb  ")
        #expect(trim("   \n\n") == "")
        #expect(trim("") == "")
    }

    @Test("選取文字頁載入本機 buffer 時去掉結尾空白列")
    func loadTrimsLocalBuffer() async {
        let model = SelectableTextModel(source: StubSource(.localBuffer), localText: { "line-1\nline-2\n    \n\n" })
        await model.load()
        #expect(model.text == "line-1\nline-2")
    }

    @Test("認得重播取本機 buffer,不認得退回主機")
    func resolveBySupport() {
        #expect(TerminalTextSource.resolve(replayRecognized: true) == .localBuffer)
        #expect(TerminalTextSource.resolve(replayRecognized: false) == .hostRead)
    }

    @Test("Pane 終端機:重播畫進本機 scrollback 後取本機 buffer,不問主機")
    func paneWithReplayUsesLocalBuffer() async throws {
        let rig = Rig()
        await rig.connect(replay: .content(PaneTerminalLocalScrollTests.replay))
        try await waitUntil { rig.rendered.contains { String(decoding: $0, as: UTF8.self).contains("hello-world") } }

        #expect(rig.model.textSource == .localBuffer)
        #expect(!(await rig.connection.typedCalls.contains { $0.hasPrefix("readPaneScreen") }))
    }

    @Test("Pane 終端機:主機不認得重播退回主機 pane.read(純文字)")
    func paneWithoutReplayReadsFromHost() async throws {
        let rig = Rig()
        await rig.connect(replay: nil)
        try await waitUntil { rig.model.status == .connected }
        await rig.connection.stub(paneScreen: "line-a\nline-b")

        #expect(rig.model.textSource == .hostRead)
        let text = try await rig.model.readHostText()
        #expect(text == "line-a\nline-b")
        let calls = await rig.connection.typedCalls
        #expect(calls.contains("readPaneScreen w1:p1 \(PaneTerminalModel.hostReadLines) text"))
    }

    @Test("Pane 終端機:重播失敗也退回主機")
    func paneWithFailedReplayReadsFromHost() async throws {
        let rig = Rig()
        await rig.connect(replay: .failure)
        try await waitUntil { rig.model.status == .connected }
        try await waitUntil { rig.model.textSource == .hostRead }

        #expect(rig.model.textSource == .hostRead)
    }

    @Test("文字頁 model:本機來源取本機文字、不讀主機")
    func localSourceUsesLocalText() async {
        let source = StubSource(.localBuffer)
        let model = SelectableTextModel(source: source, localText: { "local-text" })
        #expect(model.isLoading)
        await model.load()

        #expect(model.text == "local-text")
        #expect(model.error == nil)
        #expect(!model.isLoading)
        #expect(source.hostReads == 0)
    }

    @Test("文字頁 model:主機來源讀主機文字")
    func hostSourceReadsHost() async {
        let source = StubSource(.hostRead)
        let model = SelectableTextModel(source: source, localText: { "local-text" })
        await model.load()

        #expect(model.text == "host-text")
        #expect(source.hostReads == 1)
    }

    @Test("文字頁 model:主機讀取失敗顯示錯誤、沒有文字")
    func hostFailureShowsError() async {
        let source = StubSource(.hostRead)
        source.hostFailure = Boom()
        let model = SelectableTextModel(source: source, localText: { "local-text" })
        await model.load()

        #expect(model.text == nil)
        #expect(model.error != nil)
        #expect(!model.isLoading)
    }
}
