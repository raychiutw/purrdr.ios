import Foundation
import PurrdrCore
import Testing

@Suite("記憶體的對話副本存放處")
struct InMemoryConversationReplicaStoreTests {
    private static let replica = ConversationReplica(hostId: "H1", journalId: "J1")
    private static let other = ConversationReplica(hostId: "H2", journalId: "J2")

    @Test("存了讀得回;沒存過是 nil")
    func saveAndLoad() {
        let store = InMemoryConversationReplicaStore()
        #expect(store.load(scope: "a", chatKey: "c1") == nil)
        store.save(Self.replica, scope: "a", chatKey: "c1")
        #expect(store.load(scope: "a", chatKey: "c1") == Self.replica)
    }

    @Test("同一個聊天 key 在不同主機互不干擾")
    func scopesAreIndependent() {
        let store = InMemoryConversationReplicaStore()
        store.save(Self.replica, scope: "a", chatKey: "c1")
        store.save(Self.other, scope: "b", chatKey: "c1")
        #expect(store.load(scope: "a", chatKey: "c1") == Self.replica)
        #expect(store.load(scope: "b", chatKey: "c1") == Self.other)
    }

    @Test("再存同一個聊天會覆蓋")
    func saveOverwrites() {
        let store = InMemoryConversationReplicaStore()
        store.save(Self.replica, scope: "a", chatKey: "c1")
        store.save(Self.other, scope: "a", chatKey: "c1")
        #expect(store.load(scope: "a", chatKey: "c1") == Self.other)
    }

    @Test("remove 只刪一個聊天")
    func removeOne() {
        let store = InMemoryConversationReplicaStore()
        store.save(Self.replica, scope: "a", chatKey: "c1")
        store.save(Self.replica, scope: "a", chatKey: "c2")
        store.remove(scope: "a", chatKey: "c1")
        #expect(store.load(scope: "a", chatKey: "c1") == nil)
        #expect(store.load(scope: "a", chatKey: "c2") == Self.replica)
    }

    @Test("removeAll 清那台主機的全部,別台不動;前綴相同的主機名也不誤刪")
    func removeAllForScope() {
        let store = InMemoryConversationReplicaStore()
        store.save(Self.replica, scope: "host", chatKey: "c1")
        store.save(Self.replica, scope: "host", chatKey: "c2")
        store.save(Self.other, scope: "host-2", chatKey: "c1")
        store.removeAll(scope: "host")
        #expect(store.load(scope: "host", chatKey: "c1") == nil)
        #expect(store.load(scope: "host", chatKey: "c2") == nil)
        #expect(store.load(scope: "host-2", chatKey: "c1") == Self.other)
    }
}
