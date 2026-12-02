import Foundation

/// 放在記憶體的副本存放處(預設與測試用;app 重開就沒了)。
public final class InMemoryConversationReplicaStore: ConversationReplicaStore, @unchecked Sendable {
    private let lock = NSLock()
    private var replicas: [String: ConversationReplica] = [:]

    public init() {}

    public func load(scope: String, chatKey: String) -> ConversationReplica? { lock.withLock { replicas[Self.key(scope, chatKey)] } }

    public func save(_ replica: ConversationReplica, scope: String, chatKey: String) { lock.withLock { replicas[Self.key(scope, chatKey)] = replica } }

    public func remove(scope: String, chatKey: String) { lock.withLock { replicas[Self.key(scope, chatKey)] = nil } }

    public func removeAll(scope: String) {
        lock.withLock { replicas = replicas.filter { !$0.key.hasPrefix(Self.key(scope, "")) } }
    }

    private static func key(_ scope: String, _ chatKey: String) -> String { scope + "\u{0}" + chatKey }
}
