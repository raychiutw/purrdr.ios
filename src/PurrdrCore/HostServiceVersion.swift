import Foundation

/// 主機服務的版本(`welcome` 的 `host_service_version`)。
///
/// `1.2.3` 讀成三段數字;缺的段補 0(`1.2` 與 `1.2.0` 相同)。預發行標記(`1.2.3-beta.2`,#883)另存在 `prerelease`:
/// **門檻比較(`<`、`==`、`>=`)只看數字**——`0.19.0-beta.1` 仍算 0.19.0,功能門檻不因 beta 而錯判;
/// 「哪個比較新」(更新提示)要用 `precedes(_:)`,它依 SemVer 把預發行排在同一組數字的正式版之前。
public struct HostServiceVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    /// 預發行標記(`beta.2`),正式版是 `nil`。
    public let prerelease: String?

    public init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = nil
    }

    /// 看不懂的版本字串(含格式錯誤的預發行標記)回傳 `nil`。
    public init?(_ text: String) {
        let pieces = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = pieces.first ?? ""
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil }) else { return nil }
        var prerelease: String?
        if pieces.count == 2 {
            let identifiers = pieces[1].split(separator: ".", omittingEmptySubsequences: false)
            let valid = identifiers.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }
            guard valid else { return nil }
            prerelease = String(pieces[1])
        }
        let numbers = parts.compactMap(\.self) + Array(repeating: 0, count: 3 - parts.count)
        self.major = numbers[0]
        self.minor = numbers[1]
        self.patch = numbers[2]
        self.prerelease = prerelease
    }

    public var description: String {
        let numbers = "\(major).\(minor).\(patch)"
        return prerelease.map { "\(numbers)-\($0)" } ?? numbers
    }

    /// 只比數字(預發行標記不算)。
    public static func == (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) == (rhs.major, rhs.minor, rhs.patch)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(major)
        hasher.combine(minor)
        hasher.combine(patch)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        [lhs.major, lhs.minor, lhs.patch].lexicographicallyPrecedes([rhs.major, rhs.minor, rhs.patch])
    }

    /// 更新順序:`self` 比 `other` 舊(要更新才到 `other`)。數字先比;數字相同時預發行比正式版舊,
    /// 預發行之間逐段比(數字段依數值、數字段比文字段舊,其餘依字典序)。
    public func precedes(_ other: Self) -> Bool {
        if self < other { return true }
        if other < self { return false }
        switch (prerelease, other.prerelease) {
        case (nil, _): return false
        case (.some, nil): return true
        case (.some(let mine), .some(let theirs)): return Self.comparePrerelease(mine, theirs) == .orderedAscending
        }
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = lhs.split(separator: ".").map(String.init)
        let right = rhs.split(separator: ".").map(String.init)
        for (a, b) in zip(left, right) where a != b {
            switch (Int(a), Int(b)) {
            case (let x?, let y?): return x < y ? .orderedAscending : .orderedDescending
            case (_?, nil): return .orderedAscending
            case (nil, _?): return .orderedDescending
            case (nil, nil): return a < b ? .orderedAscending : .orderedDescending
            }
        }
        if left.count == right.count { return .orderedSame }
        return left.count < right.count ? .orderedAscending : .orderedDescending
    }
}
