import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 設定根頁帳號卡的內容(#852、ADR-0025):已登入、沒登入、後台連不上三種狀態。
@Suite("設定根頁的帳號卡")
struct AccountCardStateTests {
    static func member(email: String?) -> Member {
        Member(id: "m1", identities: [MemberIdentity(method: .apple, email: email, linkedAt: Date(timeIntervalSince1970: 0))])
    }

    @Test("已登入有 Purrdr Plus:名稱是帳號名稱,副標是「Purrdr Plus · 已開通」")
    func signedInWithPlus() {
        let card = AccountCardState(phase: .signedIn(Self.member(email: "ray@example.com")), isWorking: false, hasPlus: true)

        #expect(card == .signedIn(name: "ray@example.com", hasPlus: true))
        #expect(card.title == .text("ray@example.com"))
        #expect(card.subtitle == .plusActive)
    }

    @Test("已登入沒有 Purrdr Plus:副標是會員")
    func signedInWithoutPlus() {
        let card = AccountCardState(phase: .signedIn(Self.member(email: "ray@example.com")), isWorking: false, hasPlus: false)

        #expect(card.subtitle == .member)
    }

    @Test("已登入但沒有 email:名稱用「Purrdr Member」")
    func signedInWithoutEmail() {
        let card = AccountCardState(phase: .signedIn(Self.member(email: nil)), isWorking: false, hasPlus: false)

        #expect(card.title == .key("Purrdr Member"))
    }

    @Test("沒登入:「登入或加入會員」")
    func signedOut() {
        let card = AccountCardState(phase: .signedOut, isWorking: false, hasPlus: false)

        #expect(card == .signedOut)
        #expect(card.title == .key("Sign In or Join"))
        #expect(card.subtitle == nil)
    }

    @Test("還在讀取:骨架狀態,不閃出「沒登入」")
    func loading() {
        let card = AccountCardState(phase: .unknown, isWorking: true, hasPlus: false)

        #expect(card == .loading)
    }

    @Test("後台連不上、沒有上次的會員資料:說明連不上,仍可點進去重試")
    func unreachable() {
        let card = AccountCardState(phase: .unknown, isWorking: false, hasPlus: false)

        #expect(card == .unreachable)
        #expect(card.subtitle == .unreachable)
    }

    @Test("沒登入時沒有 Plus:即使傳入 hasPlus 也不顯示已開通")
    func signedOutIgnoresPlus() {
        let card = AccountCardState(phase: .signedOut, isWorking: false, hasPlus: true)

        #expect(card == .signedOut)
    }
}
