import Foundation

/// 聊天列表搜尋的比對與標示(#1706):空白分開的每個詞都要找得到;不分大小寫與變音符號。
public enum ChatSearch {
    /// 一段文字,`isMatch` 是要標示的部分。
    public struct Segment: Equatable, Sendable {
        public var text: String
        public var isMatch: Bool

        public init(_ text: String, isMatch: Bool = false) {
            self.text = text
            self.isMatch = isMatch
        }
    }

    package static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// 每個詞都出現在某一個欄位(不必同一個)。
    package static func matches(_ terms: [String], in fields: [String?]) -> Bool {
        terms.allSatisfy { AgentListProjection.contains($0, in: fields) }
    }

    /// 把 `text` 依符合的詞切段;重疊或相鄰的併成一段。
    package static func segments(of text: String, query: String) -> [Segment] {
        var found: [Range<String.Index>] = []
        for term in terms(query) {
            var rest = text.startIndex..<text.endIndex
            while let match = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: rest), !match.isEmpty {
                found.append(match)
                rest = match.upperBound..<text.endIndex
            }
        }
        var merged: [Range<String.Index>] = []
        for range in found.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        var segments: [Segment] = []
        var end = text.startIndex
        for range in merged {
            if end < range.lowerBound { segments.append(Segment(String(text[end..<range.lowerBound]))) }
            segments.append(Segment(String(text[range]), isMatch: true))
            end = range.upperBound
        }
        if end < text.endIndex { segments.append(Segment(String(text[end...]))) }
        return segments
    }
}
