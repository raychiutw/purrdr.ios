import Foundation

/// 期望留在後台的一組推播配對(主機端的配對檔已寫好)。
public struct PushDesiredPairing: Sendable, Equatable {
    public var keyHash: String
    /// `nil` 表示沒記過種類,註冊時不帶,後台保留原本的偏好。
    public var kinds: Set<PushKind>?
    public var profile: PushHostProfile?

    public init(keyHash: String, kinds: Set<PushKind>? = nil, profile: PushHostProfile? = nil) {
        self.keyHash = keyHash
        self.kinds = kinds
        self.profile = profile
    }
}

/// 對帳的期望狀態。
public struct PushDesiredState: Sendable, Equatable {
    /// APNs 裝置權杖(hex);還拿不到(沒授權)時是 `nil`,不註冊也不補名。
    public var deviceToken: String?
    public var pairings: [PushDesiredPairing]
    /// 待撤銷的配對雜湊;成功才從清單移除,所以離線時不會遺失。
    public var revocations: [String]
    /// 即時動態的活動權杖(hex);沒有活動時是 `nil`。
    public var activityToken: String?

    public init(deviceToken: String?, pairings: [PushDesiredPairing] = [], revocations: [String] = [], activityToken: String? = nil) {
        self.deviceToken = deviceToken
        self.pairings = pairings
        self.revocations = revocations
        self.activityToken = activityToken
    }
}

/// 後台目前已知的狀態(本機記錄的註冊成果)。
public struct PushObservedState: Sendable, Equatable {
    /// 配對雜湊 → 註冊時用的裝置權杖。
    public var registeredTokens: [String: String]
    /// 配對雜湊 → 後台記的名稱與圖示;沒有紀錄視為不知道,會補傳。
    public var backendProfiles: [String: PushHostProfile]
    public var registeredActivityToken: String?

    public init(
        registeredTokens: [String: String] = [:], backendProfiles: [String: PushHostProfile] = [:], registeredActivityToken: String? = nil
    ) {
        self.registeredTokens = registeredTokens
        self.backendProfiles = backendProfiles
        self.registeredActivityToken = registeredActivityToken
    }
}

/// 對帳器要送給後台的一個請求。
public enum PushRequest: Sendable, Equatable {
    case register(keyHash: String, deviceToken: String, kinds: Set<PushKind>?, profile: PushHostProfile?)
    case updateProfile(keyHash: String, profile: PushHostProfile)
    case revoke(keyHash: String)
    case registerActivityToken(String)
}

/// 一輪對帳的結果。
public struct PushRoundResult: Sendable, Equatable {
    public var applied: [PushRequest]
    public var failed: [PushRequest]
    /// 登入失效:這一輪在那個請求停下,之後的沒送。
    public var signedOut: Bool
}

/// 推播對帳器:期望狀態進、請求出;沒送成的下一輪自然再算出來。
public enum PushReconciler {
    public static func plan(desired: PushDesiredState, observed: PushObservedState) -> [PushRequest] {
        []
    }

    /// 依序送出 `plan` 的請求。單一失敗不擋其他請求;登入失效就停。
    public static func run(
        desired: PushDesiredState, observed: PushObservedState, send: (PushRequest) async throws -> Void
    ) async -> PushRoundResult {
        PushRoundResult(applied: [], failed: [], signedOut: false)
    }
}

extension PushObservedState {
    /// 請求送成功後的已知狀態。
    public func applying(_ request: PushRequest) -> PushObservedState {
        self
    }
}
