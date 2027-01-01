import Foundation

/// 一次联网刷新得到的现价 + 机构预测打包缓存（带保存时间与窗口标识）
struct RefreshCacheBundle: Codable {
    let quote: OilPriceQuote
    let forecast: LiveForecast?
    let savedAt: Date
    let windowKey: String
}

/// 8 小时本地缓存仓：普通刷新（打开、前台切换、普通下拉松手）在 8 小时内直接读缓存，不联网。
/// 只有「下拉按住 3 秒不松手」走强制联网刷新并刷新缓存时间。
/// 调价窗口发生切换时缓存自动失效，避免跨轮次展示旧价。
enum RefreshCacheStore {
    static let ttlSeconds: TimeInterval = 8 * 3600

    static func currentWindowKey() -> String {
        AdjustCalendar.ymd(from: AdjustCalendar.nextWindowDate())
    }

    private static func storageKey(for province: String) -> String {
        "refresh8hCache.v1." + ProvinceDirectory.shortName(province)
    }

    static func fresh(for province: String, now: Date = Date()) -> RefreshCacheBundle? {
        let key = storageKey(for: province)
        guard let data = UserDefaults.standard.data(forKey: key),
              let bundle = try? JSONDecoder().decode(RefreshCacheBundle.self, from: data) else {
            return nil
        }
        guard bundle.windowKey == currentWindowKey() else { return nil }
        let age = now.timeIntervalSince(bundle.savedAt)
        guard age >= -60, age < ttlSeconds else { return nil }
        return bundle
    }

    static func save(quote: OilPriceQuote, forecast: LiveForecast?, for province: String, now: Date = Date()) {
        // 离线回退来的旧缓存不重置 8 小时计时，避免拿旧数据冒充刚联网拉到的数据
        if quote.source.contains("缓存") { return }
        let bundle = RefreshCacheBundle(
            quote: quote,
            forecast: forecast,
            savedAt: now,
            windowKey: currentWindowKey()
        )
        if let data = try? JSONEncoder().encode(bundle) {
            UserDefaults.standard.set(data, forKey: storageKey(for: province))
        }
    }

    /// 缓存是否已超过 8 小时或已跨调价窗口（此时需要自动联网获取最新数据）
    static func isExpired(for province: String, now: Date = Date()) -> Bool {
        fresh(for: province, now: now) == nil
    }

    static func clockText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// 把一条缓存/联网的现价应用到地区模型（更新价格、曲线末点与上次调价涨跌）
    static func mergedRegion(from base: RegionPrices, quote: OilPriceQuote, updateDate: String) -> RegionPrices {
        let values: [String: Double?] = ["92": quote.p92, "95": quote.p95, "98": quote.p98, "0": quote.p0]
        let newPrices = base.prices.map { item -> FuelPrice in
            guard let v = values[item.key] ?? nil, v > 0 else { return item }
            return FuelPrice(key: item.key, name: item.name, price: v)
        }
        var newHistory = base.history
        if !newHistory.isEmpty, newHistory[newHistory.count - 1].count >= 4 {
            var last = newHistory[newHistory.count - 1]
            for (key, idx) in [("92", 0), ("95", 1), ("98", 2), ("0", 3)] {
                if let v = values[key] ?? nil, v > 0, idx < last.count { last[idx] = v }
            }
            newHistory[newHistory.count - 1] = last
        }
        var changes = [base.lastChange("92"), base.lastChange("95"), base.lastChange("98"), base.lastChange("0")]
        if let mem = ChangeMemory.values(for: base.name), mem.count == 4 {
            changes = mem
        }
        for (idx, v) in [quote.change92, quote.change95, quote.change98, quote.change0].enumerated() {
            if let v = v, idx < changes.count { changes[idx] = v }
        }
        let schedule = AdjustCalendar.current()
        return RegionPrices(
            name: base.name,
            prices: newPrices,
            updateDate: updateDate,
            nextAdjust: schedule.nextAdjust,
            remainDays: schedule.remainDays,
            history: newHistory,
            lastChanges: changes
        )
    }
}
