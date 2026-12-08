import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import Testing

/// 新裝置核准提示的排隊(#904):「稍後」只記被關掉的那一筆,不影響下一筆。
@Suite("新裝置核准提示的排隊")
struct DeviceApprovalPromptQueueTests {
    static let studio = HostSelection.host(UUID(uuidString: "DE300000-0000-4000-8000-0000000000A1")!)
    static let box = HostSelection.host(UUID(uuidString: "DE300000-0000-4000-8000-0000000000A2")!)

    static func keys(_ pairs: (HostSelection, String)...) -> [DeviceApprovalPromptKey] {
        pairs.map { DeviceApprovalPromptKey(host: $0.0, requestID: $0.1) }
    }

    @Test("沒有稍後的請求:先到的先出現")
    func firstInLineComes_first() {
        let queue = DeviceApprovalPromptQueue()
        let next = queue.next(in: Self.keys((Self.studio, "a"), (Self.studio, "b")))
        #expect(next == DeviceApprovalPromptKey(host: Self.studio, requestID: "a"))
    }

    @Test("稍後 a:下一次換 b;a 不會再跳出來")
    func postponedIsSkipped() {
        var queue = DeviceApprovalPromptQueue()
        let all = Self.keys((Self.studio, "a"), (Self.studio, "b"))
        queue.postpone(all[0])
        #expect(queue.next(in: all) == all[1])
    }

    @Test("a 被核准而離開清單後再收起畫面:只記 a,不會把接著出現的 b 當成稍後")
    func postponingTheDismissedOneDoesNotAffectTheNext() {
        var queue = DeviceApprovalPromptQueue()
        let afterApproval = Self.keys((Self.studio, "b"))
        // 畫面收起時記的是「被關掉的那一筆」(a),不是此刻排第一的 b。
        queue.postpone(DeviceApprovalPromptKey(host: Self.studio, requestID: "a"))
        #expect(queue.next(in: afterApproval) == afterApproval[0])
    }

    @Test("不同主機的同名請求識別碼互不影響")
    func sameRequestIDOnAnotherHostIsDistinct() {
        var queue = DeviceApprovalPromptQueue()
        let all = Self.keys((Self.studio, "a"), (Self.box, "a"))
        queue.postpone(all[0])
        #expect(queue.next(in: all) == all[1])
    }

    @Test("全部都稍後:沒有要跳出的")
    func allPostponed() {
        var queue = DeviceApprovalPromptQueue()
        let all = Self.keys((Self.studio, "a"))
        queue.postpone(all[0])
        #expect(queue.next(in: all) == nil)
    }

    @Test("點了某台主機的核准通知(#1016):只有那台稍後過的請求重新出現,另一台的不動")
    func reopenOnlyAffectsTappedHost() {
        var queue = DeviceApprovalPromptQueue()
        let all = Self.keys((Self.studio, "a"), (Self.box, "b"))
        queue.postpone(all[0])
        queue.postpone(all[1])
        #expect(queue.next(in: all) == nil)
        queue.reopen(host: Self.studio)
        #expect(queue.next(in: all) == all[0])
        queue.postpone(all[0])
        #expect(queue.next(in: all) == nil)
    }
}
