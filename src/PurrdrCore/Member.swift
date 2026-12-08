import Foundation

/// 會員(GLOSSARY):以 Sign in with Apple 或 Google 登入 Purrdr 後台的使用者身分。
public struct Member: Equatable, Sendable {
    public var id: String
    /// 已連結的登入方式，每種最多一個。
    public var identities: [MemberIdentity]
    /// 營運者是否替這位會員開通中繼模式(`GET /v1/members/me` 的 `relayMode`,purrdr.server#66);舊後台沒有這個欄位時是 `false`。
    public var relayMode: Bool

    public init(id: String, identities: [MemberIdentity], relayMode: Bool = false) {
        self.id = id
        self.identities = identities
        self.relayMode = relayMode
    }

    public func identity(_ method: SignInMethod) -> MemberIdentity? {
        identities.first { $0.method == method }
    }

    /// 帳號頁顯示的名稱(#246):第一個有 email 的登入方式。
    public var accountName: String? {
        identities.lazy
            .compactMap { $0.email?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    /// 帳號鈕的頭像字(#246);`nil` 時畫面用人像符號。
    public var avatarInitial: String? {
        accountName?.first.map { String($0).uppercased() }
    }
}

/// 會員連結的一種登入方式。
public struct MemberIdentity: Equatable, Sendable {
    public var method: SignInMethod
    /// 登入時的 email;Sign in with Apple 可能是轉寄地址，也可能沒有。
    public var email: String?
    public var linkedAt: Date

    public init(method: SignInMethod, email: String?, linkedAt: Date) {
        self.method = method
        self.email = email
        self.linkedAt = linkedAt
    }
}

/// 登入方式。iOS 有兩種，Android 只有 Google(ADR-0007)。
public enum SignInMethod: String, CaseIterable, Sendable {
    case apple
    case google
}

/// 向 Apple 或 Google 取得、要交給後台驗證的登入憑證。
public struct SignInCredential: Sendable, Equatable {
    public var method: SignInMethod
    public var idToken: String
    /// app 產生的 nonce 原文(後台依登入方式比對 ID token 的 nonce)。
    public var nonce: String
    /// Sign in with Apple 才有：後台拿去換 refresh token,刪除會員時撤銷。
    public var authorizationCode: String?

    public init(method: SignInMethod, idToken: String, nonce: String, authorizationCode: String? = nil) {
        self.method = method
        self.idToken = idToken
        self.nonce = nonce
        self.authorizationCode = authorizationCode
    }
}

/// 登入中的裝置(後台的工作階段,每支裝置一個):帳號頁「登入中的裝置」列出,撤銷另一支等於把它登出。
public struct SignInDevice: Equatable, Identifiable, Sendable {
    /// 工作階段 id(撤銷用)。
    public var id: String
    public var name: String?
    /// 後台的 `deviceModel`(`iPhone`、`iPad`…);沒有時是 `nil`。
    public var model: String?
    public var lastActiveAt: Date
    /// 發出目前存取權杖的那支(這支裝置):不能撤銷,要登出請用「登出」。
    public var isCurrent: Bool

    public init(id: String, name: String?, model: String?, lastActiveAt: Date, isCurrent: Bool) {
        self.id = id
        self.name = name
        self.model = model
        self.lastActiveAt = lastActiveAt
        self.isCurrent = isCurrent
    }
}

/// 合併確認摘要(409 `merge_required` 的 `error.details`,#410):兩個會員各自的登入方式、訂閱與主機數。
/// email 後台已遮蔽(只留第一個字元與網域);不含對方的會員 ID。
public struct MemberMergeSummary: Equatable, Sendable {
    public struct Side: Equatable, Sendable {
        public struct Identity: Equatable, Sendable {
            public var method: SignInMethod
            public var email: String?

            public init(method: SignInMethod, email: String?) {
                self.method = method
                self.email = email
            }
        }

        public var identities: [Identity]
        /// 有有效訂閱(含帳單寬限期與重試期)。
        public var hasActiveSubscription: Bool
        /// 主機數(不含已刪除的)。
        public var hostCount: Int

        public init(identities: [Identity], hasActiveSubscription: Bool, hostCount: Int) {
            self.identities = identities
            self.hasActiveSubscription = hasActiveSubscription
            self.hostCount = hostCount
        }
    }

    /// 兩邊都有有效訂閱時是 `false`:一個會員只能有一個訂閱,要先讓其中一邊不再有效。
    public var canMerge: Bool
    /// 目前登入的會員。
    public var current: Side
    /// 擁有這個登入方式的另一個會員。
    public var other: Side

    public init(canMerge: Bool, current: Side, other: Side) {
        self.canMerge = canMerge
        self.current = current
        self.other = other
    }
}
