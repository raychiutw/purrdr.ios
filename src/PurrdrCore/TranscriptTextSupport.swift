import Foundation

extension TranscriptPart {
    /// 不是使用者打的內容(系統註記、skill、任務通知、hand-back):整則訊息都是這些時角色是 system。
    package var isNoteOrSkill: Bool {
        switch self {
        case .note, .interruption, .skill, .taskNotification, .handBack, .shellOutput, .agentMessages: true
        default: false
        }
    }
}

extension String {
    package var isBlank: Bool { allSatisfy(\.isWhitespace) }

    /// 畫出來沒有任何可見文字:只有空白、零寬字元(格式字元,例如 U+200B)或只有空的 code fence。
    /// 這種 assistant text 若成為訊息，會是每輪第一則(帶標頭)卻沒有內容的列(#418)。
    package var hasNoVisibleText: Bool {
        func invisible(_ text: String) -> Bool {
            text.unicodeScalars.allSatisfy { $0.properties.isWhitespace || $0.properties.generalCategory == .format }
        }
        if invisible(self) { return true }
        return Markdown.parse(self).allSatisfy { block in
            if case .code(_, let code) = block { return invisible(code) }
            return false
        }
    }

    /// 超過 `limit` 個字元時截斷並加上「…」。
    package func truncated(to limit: Int) -> String {
        count > limit ? String(prefix(limit)) + "…" : self
    }

    package func replacingMatches(_ pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return self }
        return replacingMatches(regex, with: template)
    }

    /// 以預先建好的正規式取代(熱路徑用;不要每次呼叫都重新 parse pattern,#585)。
    package func replacingMatches(_ regex: NSRegularExpression, with template: String) -> String {
        regex.stringByReplacingMatches(in: self, range: NSRange(startIndex..., in: self), withTemplate: template)
    }
}
