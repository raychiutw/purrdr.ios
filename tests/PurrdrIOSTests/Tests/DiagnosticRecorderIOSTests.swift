#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 卡頓記錄器接在真正的聊天列表上(`ChatListViewController`):程式驅動捲動與內容更新時會產生記錄,離開聊天與進背景會停。
final class CollectingHitchSink: DiagnosticLogStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var all: [DiagnosticEntry] = []
    var entries: [DiagnosticEntry] { lock.withLock { all } }
    func append(_ entries: [DiagnosticEntry]) { lock.withLock { all.append(contentsOf: entries) } }
    func exportFile(meta: DiagnosticEntry?) async -> URL? { nil }
    func clear() async {}
}

@Suite(.serialized)
@MainActor
struct DiagnosticRecorderIOSTests {
    static let layoutTests = ConversationLayoutTests()

    static func recorder(_ sink: CollectingHitchSink) -> DiagnosticRecorder {
        DiagnosticRecorder(
            sink: sink, defaults: UserDefaults(suiteName: "hitch-ios-\(UUID().uuidString)")!,
            system: { HitchSystemState.current() })
    }

    static func controller(of scroll: UIScrollView) -> ChatListViewController? {
        var responder: UIResponder? = scroll
        while let current = responder {
            if let found = current as? ChatListViewController { return found }
            responder = current.next
        }
        return nil
    }

    /// 卡住主執行緒(同步函式,async 環境不能直接 sleep)。
    // fixedWait: 刻意卡住主執行緒,是被測的輸入(記錄器要量到卡幀),不是等待。
    static func blockMainThread(milliseconds: UInt32) { usleep(milliseconds * 1000) }

    static func longLines(_ count: Int) -> [String] {
        var lines = ConversationLayoutTests.lines
        for index in 0..<count {
            lines.append(ConversationLayoutTests.textLine(100 + index, "第 \(index) 則:" + ConversationLayoutTests.longText))
        }
        return lines
    }

    @Test("離開聊天(畫面移除)與進背景都會停止記錄器")
    func stopsWhenLeavingOrBackgrounded() async throws {
        let sink = CollectingHitchSink()
        let recorder = Self.recorder(sink)
        let mounted = try await Self.layoutTests.open(window: Self.longLines(10), hitchRecorder: recorder)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await Self.layoutTests.waitForFollow(mounted)
        #expect(await pollUntil(limit: Settling.limit) { mounted.window.layoutIfNeeded(); return recorder.isRunning })
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let controller = try #require(Self.controller(of: scroll))
        #expect(recorder.isRunning)

        controller.setSceneActive(false)
        #expect(!recorder.isRunning)
        controller.setSceneActive(true)
        #expect(recorder.isRunning)

        mounted.window.rootViewController = UIViewController()
        #expect(await pollUntil(limit: Settling.limit) { !recorder.isRunning })
    }

    @Test("開關關閉時列表不量測:運作條件不成立、沒有任何記錄")
    func disabledRecorderNeverRuns() async throws {
        let sink = CollectingHitchSink()
        let recorder = Self.recorder(sink)
        recorder.isEnabled = false
        var mounted = try await Self.layoutTests.open(window: Self.longLines(10), hitchRecorder: recorder)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await Self.layoutTests.waitForFollow(mounted)
        let stage = try ChatSelfSizingTests().stage(mounted)
        await stage.arrive("聊天內容") { !stage.rowIDs.isEmpty }
        let before = stage.rowIDs
        try await Self.layoutTests.push(ConversationLayoutTests.textLine(950, "新訊息"), to: &mounted)
        await stage.arrive("新訊息併入") { stage.rowIDs != before }
        // 這 90 ms 是刻意製造的卡幀(刺激,不是等待):記錄器若沒關掉,下一個畫面就會記一筆。
        Self.blockMainThread(milliseconds: 90)
        await Settling.nextFrame()
        await Settling.nextFrame()
        recorder.flush()
        #expect(!recorder.isRunning)
        #expect(sink.entries.isEmpty)
    }
}
#endif
