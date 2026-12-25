/// 讓測試等一件背景工作做完;只能等,不能取消。
package struct PendingWork: Sendable {
    private let task: Task<Void, Never>

    package init(_ task: Task<Void, Never>) { self.task = task }

    package func wait() async { await task.value }
}
