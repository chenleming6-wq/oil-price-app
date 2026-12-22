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

    var id: String { name }

    func price(_ key: String) -> Double {
        prices.first(where: { $0.key == key })?.price ?? 0
    }
}

enum AdjustStatus: String {
    case up = "上调"
    case down = "下调"
    case flat = "搁浅"
}

struct AdjustmentRound: Identifiable {
    let no: Int
    let date: String
    let weekday: String
    let status: AdjustStatus
    let reason: String
    let changes: [Double]?

    var id: Int { no }
}

extension Double {
    var priceText: String { String(format: "%.2f", self) }
}

enum SampleData {
    static let regions: [RegionPrices] = [
        RegionPrices(
            name: "湖南",
            prices: [
                FuelPrice(key: "92", name: "92号汽油", price: 7.96),
                FuelPrice(key: "95", name: "95号汽油", price: 8.47),
                FuelPrice(key: "98", name: "98号汽油", price: 9.47),
                FuelPrice(key: "0", name: "0号柴油", price: 7.76)
            ],
            updateDate: "2026-12-22",
            nextAdjust: "12月24日 24:00",
            remainDays: 2
        ),
        RegionPrices(
            name: "北京",
            prices: [
                FuelPrice(key: "92", name: "92号汽油", price: 8.02),
                FuelPrice(key: "95", name: "95号汽油", price: 8.54),
                FuelPrice(key: "98", name: "98号汽油", price: 10.04),
                FuelPrice(key: "0", name: "0号柴油", price: 7.83)
            ],
            updateDate: "2026-12-22",
            nextAdjust: "12月24日 24:00",
            remainDays: 2
        ),
        RegionPrices(
            name: "上海",
            prices: [
                FuelPrice(key: "92", name: "92号汽油", price: 7.93),
                FuelPrice(key: "95", name: "95号汽油", price: 8.44),
                FuelPrice(key: "98", name: "98号汽油", price: 9.94),
                FuelPrice(key: "0", name: "0号柴油", price: 7.74)
            ],
            updateDate: "2026-12-22",
            nextAdjust: "12月24日 24:00",
            remainDays: 2
        ),
        RegionPrices(
            name: "广东",
            prices: [
                FuelPrice(key: "92", name: "92号汽油", price: 8.01),
                FuelPrice(key: "95", name: "95号汽油", price: 8.67),
                FuelPrice(key: "98", name: "98号汽油", price: 10.17),
                FuelPrice(key: "0", name: "0号柴油", price: 7.81)
            ],
            updateDate: "2026-12-22",
            nextAdjust: "12月24日 24:00",
            remainDays: 2
        )
    ]

    static let periods = ["近一周", "近一月", "近三月", "近半年", "近一年"]

    static let series: [String: [Double]] = [
        "近一年": [6.66, 6.66, 6.68, 6.72, 6.78, 6.83, 6.91, 7.02, 7.10, 7.18, 7.24, 7.31, 7.39, 7.48, 7.56, 7.63, 7.70, 7.76, 7.82, 7.88, 7.92, 7.96, 8.02, 8.08, 8.15, 8.22, 8.29, 8.35, 8.41, 8.47, 8.53, 8.58, 8.63, 8.68, 8.74, 8.80, 8.84, 8.84, 8.72, 8.60, 8.46, 8.32, 8.18, 8.06, 7.96],
        "近半年": [7.10, 7.18, 7.24, 7.31, 7.39, 7.48, 7.56, 7.63, 7.70, 7.76, 7.82, 7.88, 7.92, 7.96, 8.02, 8.08, 8.15, 8.22, 8.29, 8.35, 8.41, 8.47, 8.53, 8.58, 8.63, 8.68, 8.74, 8.80, 8.84, 8.84, 8.72, 8.60, 8.46, 8.32, 8.18, 8.06, 7.96],
        "近三月": [8.41, 8.47, 8.53, 8.58, 8.63, 8.68, 8.74, 8.80, 8.84, 8.84, 8.72, 8.60, 8.46, 8.32, 8.18, 8.06, 7.96],
        "近一月": [8.18, 8.24, 8.29, 8.32, 8.28, 8.22, 8.15, 8.08, 8.02, 7.96],
        "近一周": [8.06, 8.06, 8.02, 7.96]
    ]

    static let dateLabels: [String: [String]] = [
        "近一年": ["2025-12-23", "2026-06-23", "2026-12-22"],
        "近半年": ["2026-06-22", "2026-09-22", "2026-12-22"],
        "近三月": ["2026-09-22", "2026-11-06", "2026-12-22"],
        "近一月": ["2026-11-22", "2026-12-07", "2026-12-22"],
        "近一周": ["12-16", "12-19", "12-22"]
    ]

    static let rounds: [AdjustmentRound] = [
        AdjustmentRound(no: 1, date: "2026年01月06日", weekday: "星期二", status: .flat,
                        reason: "国际油价波动幅度不足，未达 50 元/吨调价红线，本次调价搁浅", changes: nil),
        AdjustmentRound(no: 2, date: "2026年01月20日", weekday: "星期二", status: .up,
                        reason: "受中东局势影响，汽油/柴油零售价上调，全国平均涨幅如下", changes: [0.12, 0.13, 0.14]),
        AdjustmentRound(no: 3, date: "2026年02月03日", weekday: "星期二", status: .up,
                        reason: "国际油价小幅反弹，汽油/柴油零售价小幅上调", changes: [0.08, 0.09, 0.10]),
        AdjustmentRound(no: 4, date: "2026年02月13日", weekday: "星期五", status: .down,
                        reason: "国际油价连续回落，国内成品油价格下调", changes: [-0.11, -0.12, -0.13]),
        AdjustmentRound(no: 5, date: "2026年02月27日", weekday: "星期五", status: .flat,
                        reason: "调价金额每吨不足 50 元，本次油价不作调整", changes: nil),
        AdjustmentRound(no: 6, date: "2026年03月13日", weekday: "星期五", status: .up,
                        reason: "国际原油震荡走高，国内油价上调", changes: [0.09, 0.10, 0.11]),
        AdjustmentRound(no: 7, date: "2026年03月27日", weekday: "星期五", status: .down,
                        reason: "国际油价明显回落，国内成品油价格下调", changes: [-0.15, -0.16, -0.17]),
        AdjustmentRound(no: 8, date: "2026年04月10日", weekday: "星期五", status: .up,
                        reason: "地缘风险溢价上升，国内成品油价格上调", changes: [0.07, 0.08, 0.09])
    ]
}
