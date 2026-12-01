import Foundation

/// 聊天列表的有序增量(#765,ADR-0014 更新 2026-12-01):上一版到這一版的列 id 之間,依序的刪除與插入,加上要重畫的既有列。
/// 列表照順序套用,不再每次重建整份 snapshot;順序沒變的列原地保留。純邏輯。
public struct ChatListIncrement: Sendable, Equatable {
    public enum Operation: Sendable, Equatable {
        case delete([String])
        /// 插在 `after` 那一列後面;`nil` 是最前面。
        case insert([String], after: String?)
    }

    /// 依序套用的操作:先刪,再由上而下插入。
    public var operations: [Operation] = []
    /// 原地保留、內容變了要重畫的列(搬了位置的列刪掉重插,不在這裡)。
    public var reconfiguredIDs: [String] = []

    public init(operations: [Operation] = [], reconfiguredIDs: [String] = []) {
        self.operations = operations
        self.reconfiguredIDs = reconfiguredIDs
    }

    /// `previous` 與 `current` 的 id 各自不重複。兩版都有、相對順序最長保持不變的列原地保留,其餘兩版都有的列視為搬動。
    public static func between(previous: [String], current: [String], changedIDs: [String]) -> ChatListIncrement {
        let currentIDs = Set(current)
        var previousIndexByID: [String: Int] = [:]
        for (index, id) in previous.enumerated() {
            previousIndexByID[id] = index
        }
        let keptInCurrentOrder = current.filter { previousIndexByID[$0] != nil }
        let stayingIDs = Set(longestIncreasingRun(of: keptInCurrentOrder, by: { previousIndexByID[$0] ?? 0 }))

        var operations: [Operation] = []
        let deletedIDs = previous.filter { !currentIDs.contains($0) || !stayingIDs.contains($0) }
        if !deletedIDs.isEmpty { operations.append(.delete(deletedIDs)) }

        var pendingRun: [String] = []
        var runPredecessor: String?
        var previousID: String?
        for id in current {
            if stayingIDs.contains(id) {
                if !pendingRun.isEmpty { operations.append(.insert(pendingRun, after: runPredecessor)) }
                pendingRun = []
            } else {
                if pendingRun.isEmpty { runPredecessor = previousID }
                pendingRun.append(id)
            }
            previousID = id
        }
        if !pendingRun.isEmpty { operations.append(.insert(pendingRun, after: runPredecessor)) }

        let reconfiguredIDs = changedIDs.filter { stayingIDs.contains($0) }
        return ChatListIncrement(operations: operations, reconfiguredIDs: reconfiguredIDs)
    }

    /// 依序套用到一份列 id(驗證與診斷用;列表實際套用在 diffable snapshot 上)。
    public func applied(to ids: [String]) -> [String] {
        var result = ids
        for operation in operations {
            switch operation {
            case .delete(let deletedIDs):
                let deleted = Set(deletedIDs)
                result.removeAll { deleted.contains($0) }
            case .insert(let insertedIDs, let afterID):
                let position = afterID.flatMap { result.firstIndex(of: $0).map { $0 + 1 } } ?? 0
                result.insert(contentsOf: insertedIDs, at: position)
            }
        }
        return result
    }

    /// 依 `key` 遞增的最長子序列(patience sorting,O(n log n))。
    private static func longestIncreasingRun(of ids: [String], by key: (String) -> Int) -> [String] {
        var tailIndices: [Int] = []
        var predecessor = [Int](repeating: -1, count: ids.count)
        for index in ids.indices {
            let value = key(ids[index])
            var low = 0
            var high = tailIndices.count
            while low < high {
                let middle = (low + high) / 2
                if key(ids[tailIndices[middle]]) < value { low = middle + 1 } else { high = middle }
            }
            if low > 0 { predecessor[index] = tailIndices[low - 1] }
            if low == tailIndices.count {
                tailIndices.append(index)
            } else {
                tailIndices[low] = index
            }
        }
        var run: [String] = []
        var cursor = tailIndices.last ?? -1
        while cursor >= 0 {
            run.append(ids[cursor])
            cursor = predecessor[cursor]
        }
        return run.reversed()
    }
}
