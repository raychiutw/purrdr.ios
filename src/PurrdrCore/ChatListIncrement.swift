import Foundation

/// 聊天列表的有序增量。
public struct ChatListIncrement: Sendable, Equatable {
    public enum Operation: Sendable, Equatable {
        case delete([String])
        case insert([String], after: String?)
    }

    public var operations: [Operation] = []
    public var reconfiguredIDs: [String] = []

    public static func between(previous: [String], current: [String], changedIDs: [String]) -> ChatListIncrement {
        ChatListIncrement()
    }

    public func applied(to ids: [String]) -> [String] {
        ids
    }
}
