import Foundation

/// 全国 31 个省级地区的首页价格模型目录。
/// - 6 个重点省份使用内置的完整真实历史数据；
/// - 其余省份用全国快照（金投网 2026-12-11）的最新价 + 最近一次实际调价涨跌合成历史曲线，
///   保证 31 个地区都能在首页切换查看，且最新价与全国列表一致。
enum RegionCatalog {
    static let fallbackName = "湖南"

    /// 31 个地区的价格数据（按 ProvinceDirectory.order 排序）
    static let all: [RegionPrices] = {
        ProvinceDirectory.order.compactMap { name in
            if let rich = SampleData.regions.first(where: { $0.name == name }) {
                return rich
            }
            guard let row = NationalSnapshot.rows.first(where: { $0.region == name }) else {
                return nil
            }
            return synthesized(from: row)
        }
    }()

    /// 按简称取地区数据（优先叠加最近一次联网缓存的真实价格，其次才是目录基准值）；找不到时回退到湖南
    static func region(named raw: String) -> RegionPrices {
        let name = ProvinceDirectory.shortName(raw)
        let base = all.first(where: { $0.name == name })
            ?? all.first(where: { $0.name == fallbackName })
            ?? SampleData.regions[0]
        guard let cached = OilPriceService.cachedQuote(province: base.name) else { return base }

        let values: [String: Double?] = ["92": cached.p92, "95": cached.p95, "98": cached.p98, "0": cached.p0]
        let mergedPrices = base.prices.map { item -> FuelPrice in
            guard let value = values[item.key] ?? nil, value > 0 else { return item }
            return FuelPrice(key: item.key, name: item.name, price: value)
        }
        var history = base.history
        if !history.isEmpty, history[history.count - 1].count >= 4 {
            var last = history[history.count - 1]
            for (key, idx) in [("92", 0), ("95", 1), ("98", 2), ("0", 3)] {
                if let value = values[key] ?? nil, value > 0 { last[idx] = value }
            }
            history[history.count - 1] = last
        }
        var changes = base.lastChanges
        if let remembered = ChangeMemory.values(for: base.name), remembered.count == 4 {
            changes = remembered
        }
        for (idx, v) in [cached.change92, cached.change95, cached.change98, cached.change0].enumerated() {
            if let value = v, idx < changes.count { changes[idx] = value }
        }
        let schedule = AdjustCalendar.current()
        let dateLabel = cached.date ?? (cached.time.map { String($0.prefix(10)) } ?? "")
        return RegionPrices(
            name: base.name, prices: mergedPrices,
            updateDate: (dateLabel.isEmpty ? "实时缓存" : "缓存 " + dateLabel),
            nextAdjust: schedule.nextAdjust, remainDays: schedule.remainDays,
            history: history, lastChanges: changes
        )
    }

    /// 是否存在该简称对应的地区（用于定位结果校验）
    static func contains(_ raw: String) -> Bool {
        let name = ProvinceDirectory.shortName(raw)
        return all.contains(where: { $0.name == name })
    }

    /// 地区全称，如「湖南」→「湖南省」
    static func fullName(of raw: String) -> String {
        let name = ProvinceDirectory.shortName(raw)
        return NationalSnapshot.rows.first(where: { $0.region == name })?.fullName ?? name
    }

    /// 92 号价格文本（用于地区搜索列表）
    static func price92Text(of raw: String) -> String {
        let region = region(named: raw)
        let price = region.price("92")
        return price > 0 ? price.priceText : "—"
    }

    // MARK: - 合成历史

    /// 以湖南的 2026 年真实调价曲线为形状基准，平移差价到目标省份的最新价，
    /// 并把倒数第二个点设为「最新价 - 最近一次实际调价涨跌」，使涨跌额与全国快照一致。
    private static func synthesized(from row: NationalPrice) -> RegionPrices {
        let template = SampleData.regions[0].history
        let baseLast = template.last ?? [7.96, 8.47, 9.67, 7.76]
        let current = [row.p92, row.p95, row.p98, row.p0]
        let changes = [row.change92, row.change95, row.change98, row.change0]

        var history: [[Double]] = []
        for (index, values) in template.enumerated() {
            var line = [0.0, 0.0, 0.0, 0.0]
            for column in 0..<4 {
                line[column] = max(0.5, values[column] + (current[column] - baseLast[column]))
            }
            if index == template.count - 1 {
                for column in 0..<4 { line[column] = current[column] }
            } else if index == template.count - 2 {
                for column in 0..<4 { line[column] = max(0.5, current[column] - changes[column]) }
            }
            history.append(line)
        }

        let schedule = AdjustCalendar.current()
        return RegionPrices(
            name: row.region,
            prices: [
                FuelPrice(key: "92", name: "92号汽油", price: row.p92),
                FuelPrice(key: "95", name: "95号汽油", price: row.p95),
                FuelPrice(key: "98", name: "98号汽油", price: row.p98),
                FuelPrice(key: "0", name: "0号柴油", price: row.p0)
            ],
            updateDate: row.date,
            nextAdjust: schedule.nextAdjust,
            remainDays: schedule.remainDays,
            history: history,
            lastChanges: changes
        )
    }
}

/// 默认地区持久化键
enum RegionDefaults {
    static let defaultRegionKey = "defaultRegionName"
    static let manualRegionKey = "hasManualDefaultRegion"
    static let initialLocationKey = "hasAttemptedInitialLocation"

    static var defaultName: String {
        let raw = UserDefaults.standard.string(forKey: defaultRegionKey) ?? RegionCatalog.fallbackName
        return RegionCatalog.contains(raw) ? ProvinceDirectory.shortName(raw) : RegionCatalog.fallbackName
    }

    static var hasManualDefault: Bool {
        UserDefaults.standard.bool(forKey: manualRegionKey)
    }
}
