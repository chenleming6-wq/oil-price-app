import Foundation

/// 调价窗口日历：根据当前日期实时计算「下次调价」与「剩余天数」，不再写死。
/// - 已公布的后续窗口：2026-12-24 24:00，以及按「10 个工作日」规则推算的 2027 年全年窗口；
/// - 历史调价日来自 SampleData.historyDates（发改委公告日期）；
/// - 若已知窗口都已过去，则从最后一个窗口起按「10 个工作日」向后推算下一个窗口。
enum AdjustCalendar {
    /// 历史数据之后已公布的调价窗口（yyyy-MM-dd，当日 24:00 生效）
    static let upcomingWindows: [String] = [
        "2026-12-24",
        // 2027 年调价窗口（按 10 个工作日规则推算，当日 24:00 生效）
        "2027-01-08", "2027-01-22", "2027-02-04", "2027-02-25",
        "2027-03-11", "2027-03-25", "2027-04-09", "2027-04-23",
        "2027-05-11", "2027-05-25", "2027-06-08", "2027-06-23",
        "2027-07-07", "2027-07-21", "2027-08-04", "2027-08-18",
        "2027-09-01", "2027-09-16", "2027-09-29", "2027-10-19",
        "2027-11-02", "2027-11-16", "2027-11-30", "2027-12-14", "2027-12-28"
    ]

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let liveWindowKey = "liveNextWindowDate.v1"

    /// 记录从实时预测源同步到的官方/机构窗口日期（当日 24:00 调价）
    static func setLiveWindow(_ ymdText: String) {
        guard dayFormatter.date(from: ymdText) != nil else { return }
        UserDefaults.standard.set(ymdText, forKey: liveWindowKey)
    }

    /// 下一个调价窗口当天 00:00（调价在当天 24:00 生效，所以当天显示剩余 0 天）
    static func nextWindowDate(from now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let horizon = calendar.date(byAdding: .day, value: 35, to: today) ?? today

        // 优先采用实时源同步的窗口日期（须未过期且距今不超过 35 天）
        if let liveText = UserDefaults.standard.string(forKey: liveWindowKey),
           let liveDate = dayFormatter.date(from: liveText) {
            let start = calendar.startOfDay(for: liveDate)
            if start >= today && start <= horizon {
                return start
            }
        }

        var windows: [Date] = []
        for text in upcomingWindows + SampleData.historyDates {
            if let date = dayFormatter.date(from: text) {
                windows.append(calendar.startOfDay(for: date))
            }
        }
        windows.sort()

        if let next = windows.first(where: { $0 >= today }) {
            return next
        }

        var cursor = windows.last ?? today
        repeat {
            cursor = addWorkingDays(10, to: cursor, calendar: calendar)
        } while cursor < today
        return cursor
    }

    /// Date → "yyyy-MM-dd"（本地时区）
    static func ymd(from date: Date) -> String {
        dayFormatter.string(from: date)
    }

    /// 「12月24日 24:00」
    static func nextAdjustText(from now: Date = Date()) -> String {
        let target = nextWindowDate(from: now)
        let parts = Calendar.current.dateComponents([.month, .day], from: target)
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日 24:00"
    }

    /// 距下一个调价日还有几个自然日（当天为 0）
    static func remainDays(from now: Date = Date()) -> Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let target = calendar.startOfDay(for: nextWindowDate(from: now))
        return max(0, calendar.dateComponents([.day], from: today, to: target).day ?? 0)
    }

    /// 当前应展示的调价窗口信息
    static func current(from now: Date = Date()) -> (nextAdjust: String, remainDays: Int) {
        (nextAdjustText(from: now), remainDays(from: now))
    }

    /// 调价生效的具体时刻：窗口日当天 24:00（即次日 00:00）
    static func effectiveDate(from now: Date = Date()) -> Date {
        let start = nextWindowDate(from: now)
        return Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    }

    /// 距离下次调价生效还剩多少秒（最小为 0）
    static func remainSeconds(from now: Date = Date()) -> Int {
        max(0, Int(effectiveDate(from: now).timeIntervalSince(now)))
    }

    /// 剩余时间是否已不足 24 小时
    static func isWithin24Hours(from now: Date = Date()) -> Bool {
        remainSeconds(from: now) < 24 * 3600
    }

    /// 不足 24 小时时的具体剩余时长，如 "13 小时 25 分"、"45 分钟"
    static func shortRemainText(from now: Date = Date()) -> String {
        let seconds = remainSeconds(from: now)
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时"
        }
        return minutes > 0 ? "\(minutes) 分钟" : "不足 1 分钟"
    }

    /// 完整倒计时文案：「距离油价调价还剩：13 小时 25 分」
    static func remainCountdownText(from now: Date = Date()) -> String {
        "距离油价调价还剩：\(shortRemainText(from: now))"
    }

    /// 预测页右上角角标等紧凑位置的文案
    static func remainBadgeText(from now: Date = Date()) -> String {
        if isWithin24Hours(from: now) {
            return "还剩 \(shortRemainText(from: now))"
        }
        let days = remainDays(from: now)
        return days > 0 ? "剩余 \(days) 天" : "今晚 24:00 调价"
    }

    /// 最近一次已生效（窗口当天 24:00 已过）的调价窗口日期 yyyy-MM-dd
    static func lastPassedWindowDateString(from now: Date = Date()) -> String {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var windows: [Date] = []
        for text in upcomingWindows + SampleData.historyDates {
            if let date = dayFormatter.date(from: text) {
                windows.append(calendar.startOfDay(for: date))
            }
        }
        windows.sort()
        if let last = windows.last(where: { $0 < today }) {
            return ymd(from: last)
        }
        return "2026-12-10"
    }

    /// 本轮油价生效日（窗口次日 00:00 对应的日期），用于拦截接口旧价缓存
    static func latestEffectiveDateString(from now: Date = Date()) -> String {
        let base = dayFormatter.date(from: lastPassedWindowDateString(from: now)) ?? now
        let next = Calendar.current.date(byAdding: .day, value: 1, to: base) ?? base
        return ymd(from: next)
    }

    /// 「2026-12-24 24:00」格式的本轮生效说明
    static func lastPassedWindowText(from now: Date = Date()) -> String {
        lastPassedWindowDateString(from: now) + " 24:00"
    }

    /// 往后推 count 个工作日（周一至周五）
    private static func addWorkingDays(_ count: Int, to date: Date, calendar: Calendar) -> Date {
        var cursor = date
        var added = 0
        while added < count {
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? cursor
            let weekday = calendar.component(.weekday, from: cursor)
            if weekday != 1 && weekday != 7 {
                added += 1
            }
        }
        return cursor
    }
}
