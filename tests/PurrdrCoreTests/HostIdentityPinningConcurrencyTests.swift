import Foundation
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

@testable import PurrdrHTTPS

private final class Gate: Sendable {
    private let count = Mutex(0)
    func arrive() { count.withLock { $0 += 1 } }
    var arrived: Int { count.withLock { $0 } }
}

/// 審查修正的守門(purrdr.ios#903):判斷與寫入 pin 在同一個鎖內,並行握手不會都得到 `.remember`。
@Suite("HTTPS 主機身分釘選:並行握手")
struct HostIdentityPinningConcurrencyTests {
    @Test("沒有 pin、並行握手出示不同身分:只有一個被記下,其餘被擋下")
    func onlyOneConcurrentHandshakeRemembers() async {
        let challenge = String(repeating: "ab", count: 16)
        for _ in 0..<1000 {
            let remembered = Mutex<[HostKeyFingerprint]>([])
            let pinning = HostIdentityPinning()
            pinning.configure(pin: nil) { fingerprint in remembered.withLock { $0.append(fingerprint) } }
            let fixtures = (0..<16).map { _ in HostIdentityFixture() }
            // 先把簽章備好、再同時放行,讓判斷的視窗盡量重疊。
            let identities = fixtures.map { $0.identity(challenge: challenge) }
            let ready = Gate()

            let accepted = await withTaskGroup(of: Bool.self) { group in
                for identity in identities {
                    group.addTask {
                        ready.arrive()
                        while ready.arrived < identities.count { await Task.yield() }
                        do {
                            try pinning.check(identity: identity, challenge: challenge)
                            return true
                        } catch {
                            return false
                        }
                    }
                }
                var count = 0
                for await ok in group where ok { count += 1 }
                return count
            }

            #expect(accepted == 1)
            #expect(remembered.withLock { $0.count } == 1)
            #expect(pinning.pin == remembered.withLock { $0.first })
        }
    }
}
