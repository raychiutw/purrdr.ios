import Foundation

/// 一台主機「宣告了哪些能力」的已知結果(`HostConnection.hostAdvertises` 讀回來的三態值)。
/// 讀不到(`nil`,連不上或重連途中)**不會**蓋掉已經知道的 `true`／`false`:合併規則只寫在 `merging`,
/// 持有它的 model 一次指派、一起公布,畫面不會看到只讀到一半或被洗成未知的能力。
public struct AdvertisedCapabilities: Sendable, Equatable {
    private var known: [HostServiceFeature: Bool] = [:]

    public init() {}

    /// 這項能力:`true`／`false` 是主機宣告過(或沒宣告),`nil` 是還沒讀到過。
    public subscript(feature: HostServiceFeature) -> Bool? { known[feature] }

    /// 以新讀到的結果合併:`nil` 保留舊值,有值就更新。
    public func merging(_ read: [HostServiceFeature: Bool?]) -> AdvertisedCapabilities {
        var merged = self
        for (feature, value) in read {
            if let value { merged.known[feature] = value }
        }
        return merged
    }

    /// 向主機讀這幾項,與目前的合併後回傳(讀不到的保留舊值)。
    public func reading(_ features: [HostServiceFeature], from host: (HostServiceFeature) async -> Bool?) async -> AdvertisedCapabilities {
        var read: [HostServiceFeature: Bool?] = [:]
        for feature in features { read[feature] = await host(feature) }
        return merging(read)
    }
}
