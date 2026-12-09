import Foundation

/// 即時動態清單的一個項目(ADR-0032):推播配對雜湊加 Agent 的 pane id,與後台 `live-activity-list` 的 `{pairing, agentId}` 一一對應。
public struct PushActivityListItem: Sendable, Equatable, Codable {
    public var pairing: String
    public var agentId: String

    public init(pairing: String, agentId: String) {
        self.pairing = pairing
        self.agentId = agentId
    }
}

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
    /// 使用者選的即時動態清單(最多 3 筆;空陣列 = 不顯示卡片);`nil` 表示不管(還沒有清單、舊後台不支援、登出)。
    public var activityList: [PushActivityListItem]?

    public init(
        deviceToken: String?, pairings: [PushDesiredPairing] = [], revocations: [String] = [], activityToken: String? = nil,
        activityList: [PushActivityListItem]? = nil
    ) {
        self.deviceToken = deviceToken
        self.pairings = pairings
        self.revocations = revocations
        self.activityToken = activityToken
        self.activityList = activityList
    }
}

/// 後台目前已知的狀態(本機記錄的註冊成果)。
public struct PushObservedState: Sendable, Equatable {
    /// 配對雜湊 → 註冊時用的裝置權杖。
    public var registeredTokens: [String: String]
    /// 配對雜湊 → 後台記的名稱與圖示;沒有紀錄視為不知道,會補傳。
    public var backendProfiles: [String: PushHostProfile]
    public var registeredActivityToken: String?
    /// 後台已記下的即時動態清單(送成功才記;啟動時不知道所以是 `nil`,第一輪一定會送)。
    public var registeredActivityList: [PushActivityListItem]?

    public init(
        registeredTokens: [String: String] = [:], backendProfiles: [String: PushHostProfile] = [:], registeredActivityToken: String? = nil,
        registeredActivityList: [PushActivityListItem]? = nil
    ) {
        self.registeredTokens = registeredTokens
        self.backendProfiles = backendProfiles
        self.registeredActivityToken = registeredActivityToken
        self.registeredActivityList = registeredActivityList
    }
}

/// 對帳器要送給後台的一個請求。
public enum PushRequest: Sendable, Equatable {
    case register(keyHash: String, deviceToken: String, kinds: Set<PushKind>?, profile: PushHostProfile?)
    case updateProfile(keyHash: String, profile: PushHostProfile)
    case revoke(keyHash: String)
    case registerActivityToken(String)
    /// 活動權杖沒有了(結束即時動態、登出),後台還記著:移除。
    case removeActivityToken
    /// 整份取代這支裝置的即時動態清單(空陣列 = 不顯示卡片)。
    case setActivityList([PushActivityListItem])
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
    /// 撤銷最前(並讓被撤銷的配對這輪不註冊),接著註冊或補名,最後活動權杖。
    public static func plan(desired: PushDesiredState, observed: PushObservedState) -> [PushRequest] {
        var requests: [PushRequest] = []
        var revoked: Set<String> = []
        for keyHash in desired.revocations where revoked.insert(keyHash).inserted {
            requests.append(.revoke(keyHash: keyHash))
        }
        if let deviceToken = desired.deviceToken {
            for pairing in desired.pairings where !revoked.contains(pairing.keyHash) {
                guard observed.registeredTokens[pairing.keyHash] == deviceToken else {
                    requests.append(.register(
                        keyHash: pairing.keyHash, deviceToken: deviceToken, kinds: pairing.kinds, profile: pairing.profile.flatMap { $0.isEmpty ? nil : $0 }))
                    continue
                }
                guard let profile = pairing.profile, !profile.isEmpty else { continue }
                if let known = observed.backendProfiles[pairing.keyHash], profile.matches(name: known.name, icon: known.icon) { continue }
                requests.append(.updateProfile(keyHash: pairing.keyHash, profile: profile))
            }
        }
        if let activityToken = desired.activityToken, observed.registeredActivityToken != activityToken {
            requests.append(.registerActivityToken(activityToken))
        } else if desired.activityToken == nil, observed.registeredActivityToken != nil {
            requests.append(.removeActivityToken)
        }
        // 清單最後送:後台移除活動權杖時會連這支裝置的清單一起清掉(`removeActivityToken` 成功後本機視為未送過,下一輪補回)。
        if let list = desired.activityList, observed.registeredActivityList != list {
            requests.append(.setActivityList(list))
        }
        return requests
    }

    /// 依序送出 `plan` 的請求。單一失敗不擋其他請求;登入失效就停。在呼叫端的 actor 上執行,`send` 可以是 MainActor 的閉包。
    nonisolated(nonsending) public static func run(
        desired: PushDesiredState, observed: PushObservedState, send: (PushRequest) async throws -> Void
    ) async -> PushRoundResult {
        var result = PushRoundResult(applied: [], failed: [], signedOut: false)
        for request in plan(desired: desired, observed: observed) {
            do {
                try await send(request)
                result.applied.append(request)
            } catch BackendError.signedOut {
                result.signedOut = true
                return result
            } catch {
                result.failed.append(request)
            }
        }
        return result
    }
}

extension PushObservedState {
    /// 請求送成功後的已知狀態。
    public func applying(_ request: PushRequest) -> PushObservedState {
        var next = self
        switch request {
        case .register(let keyHash, let deviceToken, _, let profile):
            next.registeredTokens[keyHash] = deviceToken
            if let profile { next.backendProfiles[keyHash] = profile }
        case .updateProfile(let keyHash, let profile):
            next.backendProfiles[keyHash] = profile
        case .revoke(let keyHash):
            next.registeredTokens[keyHash] = nil
            next.backendProfiles[keyHash] = nil
        case .registerActivityToken(let token):
            next.registeredActivityToken = token
        case .removeActivityToken:
            next.registeredActivityToken = nil
            next.registeredActivityList = nil
        case .setActivityList(let list):
            next.registeredActivityList = list
        }
        return next
    }
}
