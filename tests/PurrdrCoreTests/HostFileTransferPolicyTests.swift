import Foundation
import PurrdrCore
import Testing

/// 主機檔案管理的傳輸大小規則(#1138、spec #1131 故事 24、25):直連 200 MiB;中繼超過 10 MiB 先確認、超過 50 MiB 不給傳。
@Suite("主機檔案管理:傳輸大小規則")
struct HostFileTransferPolicyTests {
    static let mebibyte = 1_048_576

    @Test("直連:200 MiB 以內都可以傳,超過就不給傳")
    func directLimit() {
        #expect(HostFileTransferPolicy.evaluate(size: 0, route: .direct) == .allowed)
        #expect(HostFileTransferPolicy.evaluate(size: 150 * Self.mebibyte, route: .direct) == .allowed)
        #expect(HostFileTransferPolicy.evaluate(size: 200 * Self.mebibyte, route: .direct) == .allowed)
        #expect(HostFileTransferPolicy.evaluate(size: 200 * Self.mebibyte + 1, route: .direct) == .tooLargeForDirect)
        #expect(HostFileTransferPolicy.evaluate(size: 2 * HostFileTransferPolicy.absoluteMaximum, route: .direct) == .tooLargeForDirect)
    }

    @Test("中繼:10 MiB 以內直接傳,超過先確認,超過 50 MiB 不給傳")
    func relayLimits() {
        #expect(HostFileTransferPolicy.evaluate(size: 10 * Self.mebibyte, route: .relay) == .allowed)
        #expect(HostFileTransferPolicy.evaluate(size: 10 * Self.mebibyte + 1, route: .relay) == .confirmRelayQuota)
        #expect(HostFileTransferPolicy.evaluate(size: 50 * Self.mebibyte, route: .relay) == .confirmRelayQuota)
        #expect(HostFileTransferPolicy.evaluate(size: 50 * Self.mebibyte + 1, route: .relay) == .tooLargeForRelay)
    }

    @Test("主機回報的單檔上限比這條路的上限低:說明是主機的限制;1 GiB 硬上限也封頂")
    func hostMaximum() {
        let limit = 100 * Self.mebibyte
        #expect(HostFileTransferPolicy.evaluate(size: limit, route: .direct, hostMaximum: limit) == .allowed)
        #expect(HostFileTransferPolicy.evaluate(size: limit + 1, route: .direct, hostMaximum: limit) == .exceedsHostLimit(limit: limit))
        #expect(HostFileTransferPolicy.evaluate(size: 5 * Self.mebibyte + 1, route: .relay, hostMaximum: 5 * Self.mebibyte)
            == .exceedsHostLimit(limit: 5 * Self.mebibyte))
        // 主機上限比這條路的上限高:仍以這條路的上限說明。
        #expect(HostFileTransferPolicy.evaluate(size: 300 * Self.mebibyte, route: .direct, hostMaximum: 2_147_483_648) == .tooLargeForDirect)
        #expect(HostFileTransferPolicy.absoluteMaximum == 1_073_741_824)
    }

    @Test("只有中繼模式主機走中繼規則")
    func routeFromConnectionMethod() {
        #expect(HostFileTransferPolicy.Route(.relay) == .relay)
        #expect(HostFileTransferPolicy.Route(.https) == .direct)
        #expect(HostFileTransferPolicy.Route(.tailscaleSSH) == .direct)
        #expect(HostFileTransferPolicy.Route(.openSSH) == .direct)
    }
}
