import Foundation

struct FuelPrice: Identifiable {
    let key: String
    let name: String
    let price: Double

    var id: String { key }
}

struct RegionPrices: Identifiable {
    let name: String
    let prices: [FuelPrice]
    let updateDate: String
    let nextAdjust: String
    let remainDays: Int
    /// 2026 年历次调价真实数据，每项顺序：[92, 95, 98, 0号柴油]
    let history: [[Double]]
    /// 最近一次实际调价（非搁浅）的涨跌额，顺序：[92, 95, 98, 0号柴油]；为空时取内置非搁浅快照
    var lastChanges: [Double] = []

    var id: String { name }

    func price(_ key: String) -> Double {
        prices.first(where: { $0.key == key })?.price ?? 0
    }

    /// 最近一次实际调价相对前一次的涨跌额（元/升，正为上调、负为下调）
    func lastChange(_ key: String) -> Double {
        if lastChanges.count == 4 {
            switch key {
            case "92": return lastChanges[0]
            case "95": return lastChanges[1]
            case "98": return lastChanges[2]
            default: return lastChanges[3]
            }
        }
        if let row = NationalSnapshot.rows.first(where: { $0.region == name }) {
            switch key {
            case "92": return row.change92
            case "95": return row.change95
            case "98": return row.change98
            default: return row.change0
            }
        }
        return 0
    }
}

enum AdjustStatus: String {
    case up = "上调"
    case down = "下调"
    case flat = "搁浅"
}

/// 2026 年官方调价轮次：含每吨标准品调整额与折合升价
struct AdjustmentRound: Identifiable {
    let no: Int
    let date: String
    let weekday: String
    let status: AdjustStatus
    /// 汽油标准品每吨调整额（元/吨，带符号）
    let gasPerTon: Double
    /// 柴油标准品每吨调整额（元/吨，带符号）
    let dieselPerTon: Double
    let reason: String
    /// 该省折合升价变化 [92, 95, 98, 0号柴油]（由相邻两期省内历史价差计算）
    let changes: [Double]?

    var id: Int { no }
}

/// 预测折合升价项（元/升）
struct ForecastRetailChange: Identifiable {
    let key: String
    let name: String
    let value: Double

    var id: String { key }
}

/// 计价周期内机构预测幅度节点（元/吨，负数为预计下调）
struct ForecastTrendPoint: Identifiable {
    let id: String
    let label: String
    let value: Double
}

/// 下一轮调价窗口的预测（机构测算汇总，最终以国家发改委公告为准）
struct AdjustmentForecast {
    let roundNo: Int
    let windowDate: String
    let windowText: String
    let status: AdjustStatus
    let gasPerTon: Double
    let dieselPerTon: Double
    let gasRangeText: String
    let dieselRangeText: String
    /// 三地原油变化率（%）
    let changeRate: Double
    /// 周期内原油均价（美元/桶）
    let crudeAverage: Double
    let progressedDays: Int
    let totalDays: Int
    let retail: [ForecastRetailChange]
    let trend: [ForecastTrendPoint]
    let basis: [String]
    let summary: String
    let updatedAt: String
    let source: String
    let isFinal: Bool

    var progress: Double {
        totalDays > 0 ? min(1.0, Double(progressedDays) / Double(totalDays)) : 1.0
    }
}

extension Double {
    var priceText: String { String(format: "%.2f", self) }
    /// 带符号的整数文本，用于元/吨
    var signedTonText: String {
        let rounded = Int(self.rounded())
        return rounded > 0 ? "+\(rounded)" : "\(rounded)"
    }
}

enum SampleData {
    /// 2026 年官方调价窗口（发改委公告：当日 24:00 生效，即次日零时）
    static let historyDates = [
        "2026-01-06","2026-01-20","2026-02-03","2026-02-24","2026-03-09","2026-03-23",
        "2026-04-07","2026-04-21","2026-05-08","2026-05-21","2026-06-04","2026-06-18",
        "2026-07-03","2026-07-17","2026-07-31","2026-08-14","2026-08-28","2026-09-11",
        "2026-09-24","2026-10-15","2026-10-29","2026-11-12","2026-11-26","2026-12-10",
        "2026-12-24"
    ]

    static let periods = ["近一周", "近一月", "近三月", "近半年", "近一年"]
    static let periodCounts: [String: Int] = ["近一周":2, "近一月":4, "近三月":7, "近半年":13, "近一年":25]

    /// 星期只依赖固定日期表，预计算一次，避免每次生成轮次时反复创建 DateFormatter
    private static let weekdays: [String] = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let names = ["星期日","星期一","星期二","星期三","星期四","星期五","星期六"]
        return historyDates.map { date in
            guard let d = formatter.date(from: date) else { return "" }
            let index = Calendar.current.component(.weekday, from: d) - 1
            return names[max(0, min(6, index))]
        }
    }()

    private static func makeRegion(_ name: String, p92: Double, p95: Double, p98: Double, p0: Double, history: [[Double]]) -> RegionPrices {
        let schedule = AdjustCalendar.current()
        return RegionPrices(
            name: name,
            prices: [
                FuelPrice(key: "92", name: "92号汽油", price: p92),
                FuelPrice(key: "95", name: "95号汽油", price: p95),
                FuelPrice(key: "98", name: "98号汽油", price: p98),
                FuelPrice(key: "0", name: "0号柴油", price: p0)
            ],
            updateDate: "2026-12-25",
            nextAdjust: schedule.nextAdjust,
            remainDays: schedule.remainDays,
            history: history
        )
    }

    static let regions: [RegionPrices] = [
        makeRegion("湖南", p92: 7.75, p95: 8.23, p98: 9.43, p0: 7.52, history: [
            [6.66,7.08,8.28,6.40],[6.73,7.16,8.36,6.47],[6.89,7.33,8.53,6.64],[7.03,7.48,8.68,6.79],
            [7.59,8.06,9.26,7.36],[8.51,9.04,10.24,8.33],[8.84,9.40,10.60,8.67],[8.40,8.93,10.13,8.21],
            [8.66,9.20,10.40,8.48],[8.72,9.26,10.46,8.54],[8.30,8.82,10.02,8.11],[7.89,8.39,9.59,7.68],
            [7.13,7.58,8.78,6.89],[7.37,7.84,9.04,7.14],[7.92,8.41,9.61,7.70],[7.73,8.22,9.42,7.52],
            [8.03,8.54,9.74,7.83],[8.24,8.76,9.96,8.04],[8.55,9.09,10.29,8.37],[8.55,9.09,10.29,8.37],
            [8.83,9.38,10.58,8.66],[8.31,8.84,10.04,8.12],[7.96,8.47,9.67,7.76],[7.96,8.47,9.67,7.76],[7.75,8.23,9.43,7.52]
        ]),
        makeRegion("北京", p92: 7.80, p95: 8.30, p98: 9.80, p0: 7.50, history: [
            [6.70,7.14,8.62,6.37],[6.77,7.21,8.71,6.45],[6.94,7.39,8.89,6.62],[7.08,7.53,9.03,6.76],
            [7.64,8.13,9.63,7.34],[8.57,9.12,10.62,8.31],[8.90,9.48,10.98,8.66],[8.46,9.01,10.51,8.20],
            [8.72,9.28,10.78,8.46],[8.78,9.34,10.84,8.53],[8.35,8.89,10.39,8.09],[7.94,8.45,9.95,7.66],
            [7.18,7.64,9.14,6.87],[7.42,7.90,9.40,7.12],[7.97,8.48,9.98,7.69],[7.78,8.29,9.79,7.50],
            [8.09,8.61,10.11,7.81],[8.29,8.83,10.33,8.02],[8.61,9.17,10.67,8.36],[8.61,9.17,10.67,8.36],
            [8.89,9.46,10.96,8.65],[8.37,8.91,10.41,8.11],[8.02,8.54,10.04,7.74],[8.02,8.54,10.04,7.74],[7.80,8.30,9.80,7.50]
        ]),
        makeRegion("上海", p92: 7.76, p95: 8.26, p98: 10.26, p0: 7.44, history: [
            [6.67,7.10,9.10,6.31],[6.74,7.17,9.17,6.39],[6.90,7.34,9.34,6.55],[7.04,7.49,9.49,6.70],
            [7.60,8.09,10.09,7.28],[8.53,9.07,11.07,8.24],[8.86,9.43,11.43,8.58],[8.42,8.96,10.96,8.12],
            [8.67,9.23,11.23,8.39],[8.74,9.29,11.29,8.45],[8.31,8.85,10.85,8.02],[7.90,8.41,10.41,7.59],
            [7.14,7.60,9.60,6.80],[7.38,7.85,9.85,7.05],[7.93,8.44,10.44,7.62],[7.75,8.24,10.24,7.43],
            [8.05,8.56,10.56,7.74],[8.25,8.78,10.78,7.95],[8.57,9.12,11.12,8.28],[8.57,9.12,11.12,8.28],
            [8.85,9.41,11.41,8.57],[8.33,8.87,10.87,8.03],[7.98,8.49,10.49,7.67],[7.98,8.49,10.49,7.67],[7.76,8.26,10.26,7.44]
        ]),
        makeRegion("广东", p92: 7.82, p95: 8.47, p98: 10.47, p0: 7.46, history: [
            [6.73,7.29,9.29,6.34],[6.79,7.36,9.36,6.42],[6.96,7.54,9.54,6.58],[7.10,7.69,9.69,6.73],
            [7.66,8.29,10.29,7.30],[8.58,9.30,11.30,8.26],[8.92,9.66,11.66,8.60],[8.48,9.18,11.18,8.15],
            [8.73,9.46,11.46,8.41],[8.79,9.53,11.53,8.47],[8.37,9.07,11.07,8.04],[7.96,8.62,10.62,7.62],
            [7.20,7.80,9.80,6.83],[7.44,8.06,10.06,7.08],[7.99,8.65,10.65,7.64],[7.80,8.45,10.45,7.45],
            [8.10,8.78,10.78,7.76],[8.31,9.00,11.00,7.98],[8.63,9.35,11.35,8.31],[8.63,9.35,11.35,8.31],
            [8.91,9.65,11.65,8.60],[8.39,9.09,11.09,8.06],[8.04,8.71,10.71,7.69],[8.04,8.71,10.71,7.69],[7.82,8.47,10.47,7.46]
        ]),
        makeRegion("浙江", p92: 7.77, p95: 8.26, p98: 9.76, p0: 7.44, history: [
            [6.68,7.11,8.61,6.32],[6.75,7.18,8.68,6.39],[6.91,7.35,8.85,6.56],[7.05,7.50,9.00,6.71],
            [7.61,8.09,9.59,7.28],[8.53,9.08,10.58,8.23],[8.87,9.43,10.93,8.58],[8.42,8.96,10.46,8.12],
            [8.68,9.23,10.73,8.39],[8.74,9.30,10.80,8.45],[8.32,8.85,10.35,8.02],[7.91,8.41,9.91,7.59],
            [7.15,7.61,9.11,6.81],[7.39,7.86,9.36,7.06],[7.94,8.44,9.94,7.62],[7.75,8.25,9.75,7.43],
            [8.05,8.57,10.07,7.74],[8.26,8.79,10.29,7.95],[8.58,9.12,10.62,8.28],[8.58,9.12,10.62,8.28],
            [8.85,9.42,10.92,8.57],[8.34,8.87,10.37,8.03],[7.99,8.49,9.99,7.67],[7.99,8.49,9.99,7.67],[7.77,8.26,9.76,7.44]
        ]),
        makeRegion("四川", p92: 7.89, p95: 8.43, p98: 9.63, p0: 7.50, history: [
            [6.81,7.27,8.30,6.40],[6.88,7.35,8.39,6.47],[7.04,7.52,8.58,6.64],[7.18,7.67,8.75,6.78],
            [7.73,8.26,9.43,7.35],[8.66,9.25,10.56,8.29],[8.99,9.61,10.97,8.63],[8.55,9.14,10.43,8.18],
            [8.81,9.41,10.74,8.44],[8.87,9.47,10.81,8.50],[8.45,9.03,10.30,8.08],[8.04,8.59,9.80,7.66],
            [7.28,7.78,8.88,6.88],[7.52,8.03,9.17,7.13],[8.06,8.62,9.83,7.68],[7.88,8.42,9.61,7.50],
            [8.18,8.74,9.98,7.80],[8.39,8.96,10.23,8.01],[8.70,9.30,10.61,8.34],[8.70,9.30,10.61,8.34],
            [8.98,9.59,10.95,8.62],[8.46,9.04,10.32,8.09],[8.11,8.67,9.89,7.73],[8.11,8.67,9.89,7.73],[7.89,8.43,9.63,7.50]
        ])
    ]

    // MARK: - 2026 年官方调价轮次（来源：国家发改委公告、深圳本地宝调价日历）

    private struct OfficialRound {
        let date: String
        let gas: Double
        let diesel: Double
        let note: String?
    }

    private static let officialRounds: [OfficialRound] = [
        OfficialRound(date: "2026-01-06", gas: 0, diesel: 0, note: nil),
        OfficialRound(date: "2026-01-20", gas: 85, diesel: 85, note: nil),
        OfficialRound(date: "2026-02-03", gas: 205, diesel: 105, note: nil),
        OfficialRound(date: "2026-02-24", gas: 175, diesel: 170, note: nil),
        OfficialRound(date: "2026-03-09", gas: 695, diesel: 670, note: nil),
        OfficialRound(date: "2026-03-23", gas: 1160, diesel: 1115,
                      note: "按现行机制测算，汽、柴油每吨应分别上调2205元、2120元；国家采取临时调控措施后，实际每吨分别上调1160元、1115元，为2013年现行机制实施以来首次调控。"),
        OfficialRound(date: "2026-04-07", gas: 420, diesel: 400, note: nil),
        OfficialRound(date: "2026-04-21", gas: -555, diesel: -530, note: nil),
        OfficialRound(date: "2026-05-08", gas: 320, diesel: 310, note: nil),
        OfficialRound(date: "2026-05-21", gas: 75, diesel: 70, note: nil),
        OfficialRound(date: "2026-06-04", gas: -525, diesel: -505, note: nil),
        OfficialRound(date: "2026-06-18", gas: -515, diesel: -495, note: nil),
        OfficialRound(date: "2026-07-03", gas: -950, diesel: -915,
                      note: "汽、柴油每吨分别下调950元、915元，实现“三连降”，为近6年来最大单次降幅。"),
        OfficialRound(date: "2026-07-17", gas: 300, diesel: 290, note: nil),
        OfficialRound(date: "2026-07-31", gas: 685, diesel: 655, note: nil),
        OfficialRound(date: "2026-08-14", gas: -230, diesel: -220, note: nil),
        OfficialRound(date: "2026-08-28", gas: 375, diesel: 360, note: nil),
        OfficialRound(date: "2026-09-11", gas: 260, diesel: 250, note: nil),
        OfficialRound(date: "2026-09-24", gas: 395, diesel: 385, note: nil),
        OfficialRound(date: "2026-10-15", gas: 0, diesel: 0, note: nil),
        OfficialRound(date: "2026-10-29", gas: 345, diesel: 335, note: nil),
        OfficialRound(date: "2026-11-12", gas: -645, diesel: -625, note: nil),
        OfficialRound(date: "2026-11-26", gas: -440, diesel: -425, note: nil),
        OfficialRound(date: "2026-12-10", gas: 0, diesel: 0, note: nil),
        OfficialRound(date: "2026-12-24", gas: -275, diesel: -270, note: "汽、柴油（标准品）价格每吨分别下调275元、270元。2026年调价收官，全年共25轮，呈“14涨8跌3搁浅”格局。")
    ]

    private static func roundReason(index: Int, item: OfficialRound, status: AdjustStatus) -> String {
        if let note = item.note, !note.isEmpty { return note }
        let gas = Int(abs(item.gas).rounded())
        let diesel = Int(abs(item.diesel).rounded())
        switch status {
        case .flat:
            return "调价金额每吨不足50元，本次汽、柴油价格不作调整，未调金额纳入下次调价时累加或冲抵。"
        case .up:
            return "根据国际市场油价变化情况，国内汽、柴油价格（标准品）每吨分别上调\(gas)元、\(diesel)元。"
        case .down:
            return "根据国际市场油价变化情况，国内汽、柴油价格（标准品）每吨分别下调\(gas)元、\(diesel)元。"
        }
    }

    /// 2026 年全部官方调价轮次（新→旧），并把该省相邻两期的折合升价变化附到对应轮次
    static func rounds(for region: RegionPrices) -> [AdjustmentRound] {
        let history = region.history
        var result: [AdjustmentRound] = []
        result.reserveCapacity(officialRounds.count)

        for (index, item) in officialRounds.enumerated() {
            let no = index + 1
            let status: AdjustStatus = item.gas > 0.001 ? .up : (item.gas < -0.001 ? .down : .flat)
            let parts = item.date.split(separator: "-")
            let date = parts.count == 3 ? "\(parts[0])年\(parts[1])月\(parts[2])日" : item.date
            let weekday = index < weekdays.count ? weekdays[index] : ""

            var changes: [Double]? = nil
            if status == .flat {
                changes = [0, 0, 0, 0]
            } else if index >= 1, index < history.count, history[index].count >= 4, history[index - 1].count >= 4 {
                let prev = history[index - 1]
                let cur = history[index]
                changes = [cur[0] - prev[0], cur[1] - prev[1], cur[2] - prev[2], cur[3] - prev[3]]
            }

            result.append(AdjustmentRound(
                no: no,
                date: date,
                weekday: weekday,
                status: status,
                gasPerTon: item.gas,
                dieselPerTon: item.diesel,
                reason: roundReason(index: index, item: item, status: status),
                changes: changes
            ))
        }
        return result.reversed()
    }

    // MARK: - 第 25 轮（2026-12-24 24:00）机构预测汇总

    /// 数据截至 2026-12-23（第 8 个工作日），来源：金联创、卓创资讯、隆众资讯、新华社、今日油价查看等公开测算
    static let round25Forecast = AdjustmentForecast(
        roundNo: 25,
        windowDate: "2026-12-24",
        windowText: "12月24日 24:00",
        status: .down,
        gasPerTon: -300,
        dieselPerTon: -290,
        gasRangeText: "预计汽油下调 250~310 元/吨",
        dieselRangeText: "预计柴油下调 240~300 元/吨",
        changeRate: -5.64,
        crudeAverage: 83.45,
        progressedDays: 8,
        totalDays: 10,
        retail: [
            ForecastRetailChange(key: "92", name: "92#", value: -0.24),
            ForecastRetailChange(key: "95", name: "95#", value: -0.26),
            ForecastRetailChange(key: "0", name: "0#柴油", value: -0.25)
        ],
        trend: [
            ForecastTrendPoint(id: "d1", label: "第1工作日", value: -170),
            ForecastTrendPoint(id: "d4", label: "第4工作日", value: -370),
            ForecastTrendPoint(id: "d7", label: "第7工作日", value: -310),
            ForecastTrendPoint(id: "d8", label: "第8工作日", value: -300)
        ],
        basis: [
            "本轮计价周期国际油价先跌后涨：12月11日 WTI 原油单日下跌5.75%至77.20美元/桶，布伦特下跌6.0%至84.77美元/桶，预计降幅一度逼近400元/吨。",
            "随后市场对2027年全球原油供应过剩的担忧与中东航运风险博弈，原油连续反弹；12月21日 WTI 回升至81.94美元/桶、布伦特90.61美元/桶，预计降幅随之收窄。",
            "截至第8个工作日，周期内原油均价约83.45美元/桶，三地原油变化率 -5.64%，对应汽、柴油预计每吨分别下调300元、290元。",
            "本轮为2026年最后一轮调价（第25轮）；若按预期落地，全年调价格局将由“14涨7跌3搁浅”变为“14涨8跌3搁浅”。"
        ],
        summary: "计价周期已完成80%，下调方向基本确立；受近期原油反弹影响，最终降幅仍可能小幅收窄，预计落点在汽油250~310元/吨、柴油240~300元/吨。",
        updatedAt: "2026-12-23",
        source: "金联创、卓创资讯、隆众资讯、新华社、今日油价查看等公开测算",
        isFinal: false
    )

    /// 当前下一调价窗口的预测；若 12-24 窗口已过，则返回 nil（由页面展示“新周期预测待更新”）
    static func activeForecast(from now: Date = Date()) -> AdjustmentForecast? {
        let nextWindow = AdjustCalendar.ymd(from: AdjustCalendar.nextWindowDate(from: now))
        return round25Forecast.windowDate == nextWindow ? round25Forecast : nil
    }
}
