import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 帳號頁的中繼模式用量(#981):進頁讀一次、下拉重新整理再讀;不輪詢。
/// `usage` 只在會員已開通中繼模式時有值——沒開通就是 `nil`,畫面整區不顯示。
/// 讀不到時保留上次的值並設 `problem`(畫面說明),讀成功就清掉。
@MainActor
@Observable
public final class RelayUsageModel {
    public private(set) var usage: RelayDailyUsage?
    public private(set) var problem: DisplayedError?
    public var loadFailed: Bool { problem != nil }

    private let session: MemberSession

    public init(session: MemberSession) {
        self.session = session
    }

    /// 只有已開通中繼模式的會員才讀(#1070);其他會員不送請求,並清掉舊值。
    public func load(for member: Member?) async {
        guard member?.relayMode == true else {
            usage = nil
            problem = nil
            return
        }
        await load()
    }

    public func load() async {
        do {
            usage = try await session.relayUsage()
            problem = nil
        } catch BackendError.signedOut {
            usage = nil
            problem = nil
        } catch {
            problem = DisplayedError(String(localized: "Couldn’t update Relay Mode usage. Pull down to try again."), error: error)
        }
    }
}

/// 今日用量的顯示文字。時區與語系可注入(測試固定;畫面用手機目前的)。
public struct RelayUsageText: Equatable, Sendable {
    public var usage: RelayDailyUsage
    public var timeZone: TimeZone
    public var locale: Locale
    /// 判斷「重置是不是今天」用的現在時刻(測試固定;畫面用目前時間)。
    public var now: Date

    public init(_ usage: RelayDailyUsage, timeZone: TimeZone = .current, locale: Locale = .current, now: Date = Date()) {
        self.usage = usage
        self.timeZone = timeZone
        self.locale = locale
        self.now = now
    }

    /// 「今日 250 / 1000 則」;用完時「今日已暫停」。
    public var summary: String {
        if usage.level == .exhausted { return String(localized: "Paused for today") }
        return String(localized: "Today \(usage.used) of \(usage.limit) messages")
    }

    /// 用完或快用完時多一句白話說明;平常沒有。
    public var hint: String? {
        switch usage.level {
        case .normal: nil
        case .nearLimit: String(localized: "Almost used up for today.")
        case .exhausted:
            resetsToday
                ? String(localized: "Back at \(resetTime).")
                : String(localized: "Back on \(resetDateTime).")
        }
    }

    /// 「8:00 歸零」(手機時區;後台以 UTC 0:00 歸零)。
    public var resetNote: String {
        String(localized: "Resets at \(resetTime)")
    }

    /// 歸零是不是手機時區的今天(不是的話說明要帶日期,避免跨日語意模糊)。
    public var resetsToday: Bool {
        var calendar = locale.calendar
        calendar.timeZone = timeZone
        return calendar.isDate(usage.resetsAt, inSameDayAs: now)
    }

    /// 歸零的日期與時刻(例如「Nov 28 at 8:00 AM」)。
    public var resetDateTime: String {
        var style = Date.FormatStyle(locale: locale, timeZone: timeZone).month(.abbreviated).day().hour().minute()
        style.calendar = locale.calendar
        return usage.resetsAt.formatted(style)
    }

    /// 歸零的時刻(只有時間,例如台灣 UTC 0:00 是早上 8:00)。
    public var resetTime: String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone)
        style.calendar = locale.calendar
        return usage.resetsAt.formatted(style)
    }
}

/// 一台已中繼配對的主機的顯示文字。
public struct RelayHostUsageText: Equatable, Sendable {
    public var host: RelayHostUsage

    public init(_ host: RelayHostUsage) {
        self.host = host
    }

    /// 主機名稱;沒取名(或只有空白)時用預設說法。
    public var title: String {
        let trimmed = host.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? String(localized: "Unnamed host") : trimmed
    }

    /// 「2 / 3 台裝置」。
    public var devices: String {
        String(localized: "\(host.devices) of \(host.deviceLimit) devices")
    }

    /// 滿了時說明新的裝置暫時連不上。
    public var hint: String? {
        host.level == .exhausted ? String(localized: "Full. Another device can connect once one disconnects.") : nil
    }
}
