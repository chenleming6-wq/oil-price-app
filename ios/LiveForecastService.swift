import Foundation

// MARK: - 实时机构测算模型（全部由网络实时抓取，本地只缓存最近一次真实结果）

struct ForecastFuelEstimate: Identifiable {
    let key: String
    let name: String
    let value: Double

    var id: String { key }

    var signedText: String {
        if abs(value) < 0.005 { return "0.00" }
        return value > 0 ? "+" + String(format: "%.2f", value) : String(format: "%.2f", value)
    }
}

/// 其它机构口径的测算摘要，用于多源交叉参考
struct ForecastSourceBrief: Codable, Identifiable {
    let sourceName: String
    let direction: String
    let changeTon: Double?
    let literMin: Double?
    let literMax: Double?
    let changeRate: Double?
    let sourceDate: String
    let windowDate: String

    var id: String { sourceName + "|" + sourceDate + "|" + windowDate }

    var summaryText: String {
        let tonPart: String
        if direction == "搁浅" {
            tonPart = "预计搁浅（不作调整）"
        } else if let ton = changeTon {
            tonPart = "预计\(direction)\(Int(ton.rounded()))元/吨"
        } else {
            tonPart = "预计\(direction)"
        }
        let literPart: String
        if direction == "搁浅" {
            literPart = ""
        } else if let lo = literMin, let hi = literMax {
            let sign = direction == "下调" ? "-" : "+"
            literPart = lo >= hi - 0.0001
                ? "（\(sign)\(String(format: "%.2f", hi))元/升）"
                : "（\(sign)\(String(format: "%.2f", lo))~\(String(format: "%.2f", hi))元/升）"
        } else {
            literPart = ""
        }
        return tonPart + literPart
    }
}

struct LiveForecast: Codable {
    let windowDate: String       // 窗口日 yyyy-MM-dd（当日 24:00 调价）
    let direction: String        // 上调 / 下调 / 搁浅
    let changeTon: Double?       // 每吨幅度（绝对值）
    let literMin: Double?        // 每升幅度下限（绝对值）
    let literMax: Double?        // 每升幅度上限（绝对值）
    let changeRate: Double?      // 原油变化率（% 带符号）
    let workDays: Int?           // 已统计工作日
    let totalWorkDays: Int       // 计价周期总工作日（一般 10）
    let summary: String          // 机构说明 / 原文摘要
    let sourceName: String
    let sourceDate: String       // 数据/文章日期或时间
    let fetchedAt: Double        // 抓取成功时间戳
    var alternatives: [ForecastSourceBrief] = []
    var fromCache: Bool = false

    var signedTon: Double? {
        guard let ton = changeTon else { return direction == "搁浅" ? 0 : nil }
        if direction == "搁浅" { return 0 }
        return direction == "下调" ? -ton : ton
    }

    /// 是否低于 50 元/吨调价门槛（按现行机制不足 50 元/吨不作调整）
    var belowThreshold: Bool {
        if direction == "搁浅" { return true }
        guard let ton = changeTon else { return false }
        return ton < 49.5
    }

    var directionTitle: String {
        if direction == "搁浅" { return "预计搁浅" }
        if belowThreshold, let ton = changeTon {
            return "预计\(direction) \(Int(ton.rounded())) 元/吨"
        }
        return "预计\(direction)"
    }

    var literRangeText: String {
        if direction == "搁浅" { return "0 元/升（若搁浅不作调整）" }
        let sign = direction == "下调" ? "-" : "+"
        if let lo = literMin, let hi = literMax {
            if lo >= hi - 0.0001 {
                return "\(sign)\(String(format: "%.2f", hi)) 元/升"
            }
            return "\(sign)\(String(format: "%.2f", lo))~\(String(format: "%.2f", hi)) 元/升"
        }
        if let ton = changeTon {
            let approx = ton / 1355.0
            return "约 \(sign)\(String(format: "%.2f", approx)) 元/升"
        }
        return "幅度测算更新中"
    }

    /// 各标号预计每升涨跌（带符号，参考测算值）
    var fuelEstimates: [ForecastFuelEstimate] {
        let sign: Double = direction == "下调" ? -1 : (direction == "搁浅" ? 0 : 1)
        let ton = changeTon ?? 0
        if direction == "搁浅" {
            return [
                ForecastFuelEstimate(key: "92", name: "92号", value: 0),
                ForecastFuelEstimate(key: "95", name: "95号", value: 0),
                ForecastFuelEstimate(key: "98", name: "98号", value: 0),
                ForecastFuelEstimate(key: "0", name: "0号柴油", value: 0)
            ]
        }
        // 若来源给出升价区间，区间下限对应 92 号、上限对应柴油/高标号，中间标号线性插值；
        // 未给出区间时按汽油/柴油常用吨升换算系数折算参考值。
        let lo = literMin
        let hi = literMax
        func interp(_ ratio: Double, fallbackDivisor: Double) -> Double {
            if let l = lo, let h = hi {
                return (l + (h - l) * ratio) * sign
            }
            return ton / fallbackDivisor * sign
        }
        return [
            ForecastFuelEstimate(key: "92", name: "92号", value: interp(0.0, fallbackDivisor: 1360)),
            ForecastFuelEstimate(key: "95", name: "95号", value: interp(0.4, fallbackDivisor: 1320)),
            ForecastFuelEstimate(key: "98", name: "98号", value: interp(0.75, fallbackDivisor: 1280)),
            ForecastFuelEstimate(key: "0", name: "0号柴油", value: interp(1.0, fallbackDivisor: 1180))
        ]
    }

    /// 首页「下次调价」下方的机构测算说明（对齐参考 App 文案风格）
    var homeSummaryText: String {
        var parts: [String] = []
        let toneLead: String
        if direction == "搁浅" {
            toneLead = "据机构测算，本轮调价预计搁浅"
        } else if let ton = changeTon {
            toneLead = "据机构测算，汽柴油预计\(direction)\(Int(ton.rounded()))元/吨"
        } else {
            toneLead = "据机构测算，本轮预计\(direction)"
        }
        if let rate = changeRate {
            let dayPart = workDays.map { "（已统计 \($0)/\(totalWorkDays) 个工作日）" } ?? ""
            parts.append(toneLead + "，原油变化率 \(String(format: "%.2f", rate))%" + dayPart)
        } else {
            parts.append(toneLead)
        }
        if direction != "搁浅", literMin != nil || changeTon != nil {
            parts.append("折合每升约 \(literRangeText)")
        }
        if belowThreshold {
            parts.append("按现行机制，若最终调幅不足每吨 50 元，汽、柴油价格不作调整")
        } else {
            parts.append("最终调价结果以国家发改委公告为准")
        }
        let sourceLine = fromCache
            ? "缓存来源：\(sourceName) · 数据日期 \(sourceDate)（联网后自动更新）"
            : "来源：\(sourceName) · \(sourceDate)"
        return parts.joined(separator: "。") + "。\n" + sourceLine
    }

    var fetchedClockText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: fetchedAt))
    }
}

// MARK: - 最近一次非搁浅涨跌记忆（来自实时源，替代写死的长期涨跌快照）

enum ChangeMemory {
    private static let key = "lastNonZeroChanges.v1"

    static func record(region: String, values: [Double?]) {
        let short = ProvinceDirectory.shortName(region)
        guard !short.isEmpty else { return }
        let existing = all()[short] ?? []
        var merged: [Double] = [0, 0, 0, 0]
        for i in 0..<4 {
            if i < values.count, let v = values[i] {
                merged[i] = v
            } else if i < existing.count {
                merged[i] = existing[i]
            }
        }
        // 只要有一列非零就记为一次有效调整记录（全 0 可能是搁浅轮，不覆盖历史非零涨跌）
        guard merged.contains(where: { abs($0) > 0.0001 }) else { return }
        var dict = all()
        dict[short] = merged
        UserDefaults.standard.set(try? JSONSerialization.data(withJSONObject: dict), forKey: key)
    }

    static func values(for region: String) -> [Double]? {
        all()[ProvinceDirectory.shortName(region)]
    }

    static func value(for region: String, key: String) -> Double? {
        guard let arr = values(for: region), arr.count == 4 else { return nil }
        switch key {
        case "92": return arr[0]
        case "95": return arr[1]
        case "98": return arr[2]
        default: return arr[3]
        }
    }

    private static func all() -> [String: [Double]] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: [Double]] else {
            return [:]
        }
        return obj
    }
}

// MARK: - 机构预测多源抓取服务

enum ForecastService {
    private static let cacheKey = "liveForecastCache.v1"

    /// 首页冷启动先用最近一次真实缓存（仅限当前窗口，且明确标注缓存）
    static func cached(now: Date = Date()) -> LiveForecast? {
        guard let raw = UserDefaults.standard.data(forKey: cacheKey),
              var item = try? JSONDecoder().decode(LiveForecast.self, from: raw) else { return nil }
        let currentWindow = AdjustCalendar.ymd(from: AdjustCalendar.nextWindowDate(from: now))
        guard item.windowDate == currentWindow else { return nil }
        item.fromCache = true
        return item
    }

    /// 多源并发抓取：GitHub 开源日更数据 + 金投原油网日更机构测算 + 60s 开源接口
    static func fetch(province: String, now: Date = Date()) async -> LiveForecast? {
        let expectedWindow = AdjustCalendar.ymd(from: AdjustCalendar.nextWindowDate(from: now))
        let provinceParam = province

        let collected: [LiveForecast] = await withTaskGroup(of: [LiveForecast].self) { group in
            group.addTask { await fetchGitHubOpenData(expectedWindow: expectedWindow, now: now) }
            group.addTask { await fetchCngold(expectedWindow: expectedWindow, now: now) }
            group.addTask { await fetch60s(province: provinceParam, expectedWindow: expectedWindow, now: now) }
            var all: [LiveForecast] = []
            for await batch in group {
                all.append(contentsOf: batch)
            }
            return all
        }

        // 严格窗口校验：只保留属于「当前下一轮窗口」的预测，防止上一窗口残留
        let valid = collected.filter { $0.windowDate == expectedWindow }
        guard !valid.isEmpty else {
            return cached(now: now)
        }

        // 评分：优先有变化率/工作日等完整字段、有每升区间、日期更新、非缓存的源
        func score(_ item: LiveForecast) -> Int {
            var s = 0
            if item.changeRate != nil { s += 3 }
            if item.workDays != nil { s += 2 }
            if item.literMin != nil && item.literMax != nil { s += 2 }
            if item.direction != "搁浅" || item.changeTon != nil { s += 1 }
            // 来源优先级微调（同分时优先金投原文/开源日更）
            if item.sourceName.contains("金投") { s += 1 }
            return s
        }
        let sorted = valid.sorted { lhs, rhs in
            if score(lhs) != score(rhs) { return score(lhs) > score(rhs) }
            if lhs.sourceDate != rhs.sourceDate { return lhs.sourceDate > rhs.sourceDate }
            return lhs.fetchedAt > rhs.fetchedAt
        }
        var primary = sorted[0]

        // 同一吨价口径下互补每升区间（不混用不同吨价的区间）
        if primary.literMin == nil || primary.literMax == nil {
            if let match = sorted.first(where: { $0.literMin != nil && $0.literMax != nil && abs(($0.changeTon ?? -1) - (primary.changeTon ?? -2)) < 0.01 }) {
                primary = LiveForecast(
                    windowDate: primary.windowDate, direction: primary.direction,
                    changeTon: primary.changeTon, literMin: match.literMin, literMax: match.literMax,
                    changeRate: primary.changeRate, workDays: primary.workDays, totalWorkDays: primary.totalWorkDays,
                    summary: primary.summary, sourceName: primary.sourceName, sourceDate: primary.sourceDate,
                    fetchedAt: primary.fetchedAt, alternatives: primary.alternatives, fromCache: false
                )
            }
        }

        // 汇总其它独立来源口径（按来源名去重，最多 4 条）
        var seenSources: Set<String> = [primary.sourceName]
        var briefs: [ForecastSourceBrief] = []
        for item in sorted where item.sourceName != primary.sourceName {
            guard !seenSources.contains(item.sourceName) else { continue }
            seenSources.insert(item.sourceName)
            briefs.append(ForecastSourceBrief(
                sourceName: item.sourceName, direction: item.direction, changeTon: item.changeTon,
                literMin: item.literMin, literMax: item.literMax, changeRate: item.changeRate,
                sourceDate: item.sourceDate, windowDate: item.windowDate
            ))
            if briefs.count >= 4 { break }
        }
        primary.alternatives = briefs
        primary.fromCache = false

        // 同步实时窗口日期（如官方调整窗口与本地推算不同时自动纠正）
        AdjustCalendar.setLiveWindow(primary.windowDate)
        if let data = try? JSONEncoder().encode(primary) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
        return primary
    }

    // MARK: 源 1：GitHub 开源日更数据 zqzess/openApiData（jsDelivr CDN 国内直连）

    private static func fetchGitHubOpenData(expectedWindow: String, now: Date) async -> [LiveForecast] {
        let calendar = shanghaiCalendar
        let hosts = [
            "https://fastly.jsdelivr.net",
            "https://gcore.jsdelivr.net",
            "https://cdn.jsdelivr.net"
        ]
        var results: [LiveForecast] = []

        // 当日文件 + 前一日文件（每日多次更新，跨时区/节假日回退最近日更文件）
        for dayOffset in 0..<3 {
            guard let dayDate = calendar.date(byAdding: .day, value: -dayOffset, to: now) else { continue }
            let ymdCompact = compactFormatter.string(from: dayDate)
            let subPath = "\(ymdCompact.prefix(4))/\(ymdCompact.dropFirst(4).prefix(2))/\(ymdCompact).json"
            for host in hosts {
                let url = "\(host)/gh/zqzess/openApiData@main/gasolinePrice/\(subPath)"
                guard let obj = try? await requestJSON(urlString: url, timeout: 8) as? [String: Any] else { continue }
                if let parsed = parseOpenApiJSON(obj, expectedWindow: expectedWindow, now: now) {
                    results.append(parsed)
                    break
                }
            }
            if !results.isEmpty { break }
        }
        return results
    }

    private static func parseOpenApiJSON(_ obj: [String: Any], expectedWindow: String, now: Date) -> LiveForecast? {
        guard let message = stringValue(obj["message"]), !message.isEmpty else { return nil }
        // message 形如：「下次油价1月8日24时调整， 目前预计上调90元/吨(0.07元/升-0.08元/升)...」
        guard let windowDate = parseWindowDate(in: message, now: now), windowDate == expectedWindow else {
            return nil
        }
        let news = obj["news"] as? [String: Any]
        let newsText = stringValue(news?["text"]) ?? ""
        guard let core = parseForecastCore(in: message, now: now) else { return nil }

        let rawToday = stringValue(obj["today"]) ?? ""
        let sourceDate: String = rawToday.count >= 10 ? String(rawToday.prefix(10)) : rawToday
        var summary = message
        if let newsDate = stringValue(news?["date"]), !newsText.isEmpty {
            summary = "参考资讯（\(newsDate)）：\(newsText)"
        }
        return LiveForecast(
            windowDate: windowDate, direction: core.direction,
            changeTon: core.ton, literMin: core.literMin, literMax: core.literMax,
            changeRate: nil, workDays: nil, totalWorkDays: 10,
            summary: summary, sourceName: "开源日更·汽油价格网", sourceDate: sourceDate,
            fetchedAt: now.timeIntervalSince1970
        )
    }

    // MARK: 源 2：金投原油网日更预测文章（国内直连、含原油变化率与工作日进度）

    private static func fetchCngold(expectedWindow: String, now: Date) async -> [LiveForecast] {
        let listURLs = [
            "https://energy.cngold.org/oilpro.html",
            "https://energy.cngold.org/",
            "https://energy.cngold.org/qiyou.html"
        ]
        var candidates: [(url: String, pubDate: String, idNum: Int)] = []
        var seen = Set<String>()

        for listURL in listURLs {
            guard let html = try? await requestText(urlString: listURL, timeout: 8, accept: "text/html,*/*") else { continue }
            // 同时提取 <a> 开标签（含自身 title 属性）与内部文本，避免串取相邻文章标题
            let pattern = #"(<a[^>]*href="https://energy\.cngold\.org/c/(\d{4}-\d{2}-\d{2})/c(\d+)\.html"[^>]*>)([\s\S]{0,200}?)</a>"#
            for match in matches(in: html, pattern: pattern) where match.count >= 4 {
                let openTag = match[0]
                let pubDate = match[1]
                let idNum = Int(match[2]) ?? 0
                let innerText = stripHTML(match[3])
                let tagTitle = firstMatchGroups(in: openTag, pattern: #"title="([^"]+)""#)?.first ?? ""
                let combined = (tagTitle + " " + innerText).replacingOccurrences(of: " ", with: "")
                // URL 本身即文章页地址，开标签里若无完整 URL 字符串可从正则再取一次
                let isForecast = combined.contains("油价调整最新消息") || combined.contains("预计上调") || combined.contains("预计下调") || combined.contains("预计搁浅")
                let urlPattern = #"href="(https://energy\.cngold\.org/c/\d{4}-\d{2}-\d{2}/c\d+\.html)""#
                guard isForecast, let url = firstMatchGroups(in: openTag, pattern: urlPattern)?.first, !seen.contains(url) else { continue }
                seen.insert(url)
                candidates.append((url, pubDate, idNum))
            }
            if !candidates.isEmpty { break }
        }

        candidates.sort { lhs, rhs in
            if lhs.pubDate != rhs.pubDate { return lhs.pubDate > rhs.pubDate }
            return lhs.idNum > rhs.idNum
        }
        // 取最新 3 篇候选文章并发请求，防止单篇正文不匹配或格式微调
        let top = Array(candidates.prefix(3))
        guard !top.isEmpty else { return [] }

        return await withTaskGroup(of: LiveForecast?.self) { group in
            for candidate in top {
                group.addTask { await fetchCngoldArticle(url: candidate.url, pubDate: candidate.pubDate, expectedWindow: expectedWindow, now: now) }
            }
            var out: [LiveForecast] = []
            for await item in group {
                if let item { out.append(item) }
            }
            return out
        }
    }

    private static func fetchCngoldArticle(url: String, pubDate: String, expectedWindow: String, now: Date) async -> LiveForecast? {
        var html = try? await requestText(urlString: url, timeout: 8, accept: "text/html,*/*")
        if html == nil, let idRange = url.range(of: #"c\d+\.html$"#, options: .regularExpression) {
            let num = url[idRange].dropFirst().dropLast(5)
            let mobile = "https://m.cngold.org/energy/xw\(num).html"
            html = try? await requestText(urlString: mobile, timeout: 8, accept: "text/html,*/*")
        }
        guard let html else { return nil }

        // 只取正文开头第一段机构测算（避免后面「历史油价调整」表格里的旧日期干扰）
        var bodyText = ""
        if let z = html.range(of: "id=\"zoom\"") {
            let tail = String(html[z.upperBound...])
            let end = tail.range(of: "【")?.lowerBound
            let chunk = end.map { String(tail[..<$0]) } ?? String(tail.prefix(3500))
            bodyText = stripHTML(String(chunk.prefix(5000)))
        }
        if bodyText.isEmpty {
            bodyText = stripHTML(html)
        }
        let title = firstMatch(in: html, pattern: #"<title>(.*?)</title>"#) ?? ""
        let combined = title + "。" + String(bodyText.prefix(700))

        guard let windowDate = parseWindowDate(in: combined, now: now), windowDate == expectedWindow else {
            return nil
        }
        // 正文首段是「原油变化率为X%，经过N个工作日统计，国内汽柴油零售价预计上调油价XX元/吨」
        // 去掉全部空白后再匹配，彻底规避标签换行/空格拆分关键词的问题
        let compactBody = bodyText.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        let compactCombined = combined.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        let core = parseForecastCore(in: bodyText, now: now) ?? parseForecastCore(in: title, now: now)
        guard let core else { return nil }
        let rate = firstDouble(in: compactCombined, pattern: #"原油变化率为?([+-]?\d+(?:\.\d+)?)%"#)
        let days = firstInt(in: compactBody, pattern: #"经过(\d+)个工作日"#)

        // 提取首段完整句子作为机构说明（截到句号为止）
        let firstSentence: String = {
            let cleaned = bodyText.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            if let dot = cleaned.firstIndex(of: "。") {
                return String(cleaned[...dot])
            }
            return String(cleaned.prefix(160))
        }()

        return LiveForecast(
            windowDate: windowDate, direction: core.direction,
            changeTon: core.ton, literMin: core.literMin, literMax: core.literMax,
            changeRate: rate, workDays: days, totalWorkDays: 10,
            summary: firstSentence.isEmpty ? title : firstSentence,
            sourceName: "金投原油网·机构测算", sourceDate: pubDate,
            fetchedAt: now.timeIntervalSince1970
        )
    }

    // MARK: 源 3：60s 开源接口（vikiboss/60s，/v3 优先、/v2 兜底）

    private static func fetch60s(province: String, expectedWindow: String, now: Date) async -> [LiveForecast] {
        let encoded = province.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? province
        let urls = [
            "https://60s-api.viki.moe/v3/fuel-price?location=\(encoded)",
            "https://60s-api.viki.moe/v2/fuel-price?region=\(encoded)"
        ]
        for url in urls {
            guard let obj = try? await requestJSON(urlString: url, timeout: 7) as? [String: Any] else { continue }
            let root = (obj["data"] as? [String: Any]) ?? obj
            guard let trend = root["trend"] as? [String: Any] else { continue }

            let direction = stringValue(trend["direction"]) ?? "上调"
            let ton = doubleValue(trend["changeTon"]) ?? doubleValue(trend["change_ton"])
            let literMin = doubleValue(trend["changeLiterMin"]) ?? doubleValue(trend["change_liter_min"])
            let literMax = doubleValue(trend["changeLiterMax"]) ?? doubleValue(trend["change_liter_max"])
            let nextText = stringValue(trend["nextAdjustmentText"]) ?? stringValue(trend["nextAdjustment"]) ?? stringValue(trend["next_adjustment_date"]) ?? ""
            let fullNext = stringValue(trend["nextAdjustment"]) ?? ""

            var windowYMD: String? = nil
            if fullNext.count >= 10 {
                let prefix = String(fullNext.prefix(10))
                if prefix.dropFirst(4).hasPrefix("-") { windowYMD = prefix }
            }
            if windowYMD == nil, !nextText.isEmpty {
                windowYMD = parseWindowDate(in: "下次油价\(nextText)调整", now: now)
            }
            guard let w = windowYMD, w == expectedWindow else { continue }

            let cleanDirection = direction == "下调" ? "下调" : (direction == "搁浅" ? "搁浅" : "上调")
            let hasLiter = (literMin ?? 0) > 0 || (literMax ?? 0) > 0
            let summary = stringValue(trend["description"]) ?? "60s 开源接口实时汇总（源自汽油价格网）"
            let updatedRaw = stringValue(root["updated"]) ?? ""
            let item = LiveForecast(
                windowDate: w, direction: cleanDirection,
                changeTon: cleanDirection == "搁浅" ? 0 : ton,
                literMin: hasLiter ? literMin : nil, literMax: hasLiter ? literMax : nil,
                changeRate: nil, workDays: nil, totalWorkDays: 10,
                summary: summary, sourceName: "60s 开源接口",
                sourceDate: updatedRaw.count >= 10 ? String(updatedRaw.prefix(10)) : dayFormatter.string(from: now),
                fetchedAt: now.timeIntervalSince1970
            )
            return [item]
        }
        return []
    }

    // MARK: 通用文本解析工具

    private struct ForecastCore {
        let direction: String
        let ton: Double?
        let literMin: Double?
        let literMax: Double?
    }

    private static func parseForecastCore(in rawText: String, now: Date) -> ForecastCore? {
        let text = stripHTML(rawText).replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        // 1. 方向：优先匹配「预计上调/下调…元/吨」（注意某些源括号里涨跌词有误，只认主句）
        // firstMatchGroups 返回纯捕获分组数组：m[0] 为第 1 组、m[1] 为第 2 组
        if let m = firstMatchGroups(in: text, pattern: #"预计(上调|下调|上涨|下跌)(?:油价)?(\d+(?:\.\d+)?)元/吨"#), m.count >= 2 {
            let word = m[0]
            let dir = (word == "下调" || word == "下跌") ? "下调" : "上调"
            let ton = Double(m[1])
            let (lo, hi) = parseLiterRange(in: text)
            return ForecastCore(direction: dir, ton: ton, literMin: lo, literMax: hi)
        }
        // 2. 标题简写：「油价预计上调40元/吨」
        if let m = firstMatchGroups(in: text, pattern: #"预计(上调|下调)(\d+(?:\.\d+)?)元/吨"#), m.count >= 2 {
            let (lo, hi) = parseLiterRange(in: text)
            return ForecastCore(direction: m[0] == "下调" ? "下调" : "上调", ton: Double(m[1]), literMin: lo, literMax: hi)
        }
        // 3. 搁浅写法
        if text.range(of: #"预计(搁浅|不调整|不作调整)"#, options: .regularExpression) != nil
            || text.range(of: #"油价(搁浅|不调整|不作调整)"#, options: .regularExpression) != nil {
            return ForecastCore(direction: "搁浅", ton: 0, literMin: 0, literMax: 0)
        }
        // 4. 仅方向无吨价
        if text.contains("预计上调") {
            let (lo, hi) = parseLiterRange(in: text)
            return ForecastCore(direction: "上调", ton: nil, literMin: lo, literMax: hi)
        }
        if text.contains("预计下调") {
            let (lo, hi) = parseLiterRange(in: text)
            return ForecastCore(direction: "下调", ton: nil, literMin: lo, literMax: hi)
        }
        return nil
    }

    private static func parseLiterRange(in text: String) -> (Double?, Double?) {
        // 匹配括号内或紧跟的 X元/升-Y元/升（忽略中间夹杂的「上涨/下跌」字样，方向由主句决定）
        if let m = firstMatchGroups(in: text, pattern: #"(\d+(?:\.\d+)?)元/升[-~～至](?:上涨|下跌|上调|下调)?(\d+(?:\.\d+)?)元/升"#), m.count >= 2 {
            return (Double(m[0]), Double(m[1]))
        }
        if let single = firstDouble(in: text, pattern: #"(\d+\.\d+)元/升"#), single > 0 {
            return (single, single)
        }
        return (nil, nil)
    }

    /// 从文本解析「下次油价X月X日24时调整」或「将于YYYY年M月D日24时…进行/开启」的窗口日期
    private static func parseWindowDate(in rawText: String, now: Date) -> String? {
        let text = stripHTML(rawText).replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        let calendar = shanghaiCalendar
        let nowYear = calendar.component(.year, from: now)
        let nowMonth = calendar.component(.month, from: now)

        // 带完整年份：2027年1月8日24时
        if let m = firstMatchGroups(in: text, pattern: #"(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日\s*24\s*(?:时|:00)"#), m.count >= 3 {
            if let y = Int(m[0]), let mo = Int(m[1]), let d = Int(m[2]), let date = calendar.date(from: DateComponents(year: y, month: mo, day: d)) {
                return dayFormatter.string(from: date)
            }
        }
        // 无年份：下次油价1月8日24时 / 将于1月8日24时
        if let m = (firstMatchGroups(in: text, pattern: #"(?:下次油价|窗口将于|窗口时间.*?)(\d{1,2})\s*月\s*(\d{1,2})\s*日\s*24\s*(?:时|:00)"#)
            ?? firstMatchGroups(in: text, pattern: #"(\d{1,2})\s*月\s*(\d{1,2})\s*日\s*24\s*时\s*调整"#)), m.count >= 2 {
            if let mo = Int(m[0]), let d = Int(m[1]) {
                var year = nowYear
                // 跨年后当月份很小、窗口月份为 12（或相差超过半年）时，年份取上一年/下一年合理推断
                if nowMonth <= 3 && mo >= 10 { year = nowYear - 1 }
                else if nowMonth >= 10 && mo <= 3 { year = nowYear + 1 }
                if let date = calendar.date(from: DateComponents(year: year, month: mo, day: d)) {
                    return dayFormatter.string(from: date)
                }
            }
        }
        return nil
    }

    private static var shanghaiCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let compactFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyyMMdd"
        return f
    }()

    // MARK: 网络与正则基础

    private static func makeRequest(_ urlString: String, timeout: TimeInterval, accept: String) -> URLRequest? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        return req
    }

    private static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let task = Task { try await URLSession.shared.data(for: request) }
        return try await task.value
    }

    private static func requestData(urlString: String, timeout: TimeInterval, accept: String) async throws -> Data {
        guard let req = makeRequest(urlString, timeout: timeout, accept: accept) else { throw URLError(.badURL) }
        let (data, response) = try await send(req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func requestText(urlString: String, timeout: TimeInterval, accept: String) async throws -> String {
        let data = try await requestData(urlString: urlString, timeout: timeout, accept: accept)
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        // 少数老页面 GB18030/GBK：尝试系统编码转换
        let gbk = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let str = String(data: data, encoding: String.Encoding(rawValue: gbk)) { return str }
        return String(decoding: data, as: UTF8.self)
    }

    private static func requestJSON(urlString: String, timeout: TimeInterval) async throws -> Any {
        let data = try await requestData(urlString: urlString, timeout: timeout, accept: "application/json, text/plain, */*")
        return try JSONSerialization.jsonObject(with: data, options: [])
    }

    private static func stripHTML(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: #"<script[\s\S]*?</script>"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<style[\s\S]*?</style>"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<br\s*/?>"#, with: "，", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&#160;", " "), ("&ldquo;", "“"), ("&rdquo;", "”")
        ]
        for (k, v) in entities { text = text.replacingOccurrences(of: k, with: v) }
        text = text.replacingOccurrences(of: #"[ \t\r\n]+"#, with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 返回匹配到的捕获分组列表（每组数组下标 0 对应正则第 1 个捕获组，不含完整匹配）
    private static func matches(in text: String, pattern: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            var groups: [String] = []
            for i in 1..<match.numberOfRanges {
                let r = match.range(at: i)
                if r.location != NSNotFound, let swiftRange = Range(r, in: text) {
                    groups.append(String(text[swiftRange]))
                } else {
                    groups.append("")
                }
            }
            return groups
        }
    }

    private static func firstMatchGroups(in text: String, pattern: String) -> [String]? {
        matches(in: text, pattern: pattern).first
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        firstMatchGroups(in: text, pattern: pattern)?.first
    }

    private static func firstDouble(in text: String, pattern: String) -> Double? {
        firstMatchGroups(in: text, pattern: pattern).flatMap { $0.first }.flatMap { Double($0) }
    }

    private static func firstInt(in text: String, pattern: String) -> Int? {
        firstMatchGroups(in: text, pattern: pattern).flatMap { $0.first }.flatMap { Int($0) }
    }

    private static func stringValue(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }
}

// MARK: - 官方调价历史在线同步（搜油价 /tiaojia，自动追加新周期官方结果）

struct OnlineOfficialRound: Codable {
    let windowDate: String   // 窗口日（当日 24:00 调价）
    let gas: Double          // 汽油标准品吨价调整（带符号）
    let diesel: Double       // 柴油标准品吨价调整（带符号）
    let text: String         // 原始摘要
}

enum OfficialHistoryService {
    private static let cacheKey = "onlineOfficialRounds.v1"

    static func cached() -> [OnlineOfficialRound] {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let rows = try? JSONDecoder().decode([OnlineOfficialRound].self, from: data) else { return [] }
        return rows
    }

    static func fetch() async -> [OnlineOfficialRound] {
        guard let url = URL(string: "https://www.soyoujia.cn/tiaojia") else { return cached() }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 10)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,*/*", forHTTPHeaderField: "Accept")
        let request = req
        do {
            let task = Task { try await URLSession.shared.data(for: request) }
            let (data, response) = try await task.value
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return cached() }
            let html = String(decoding: data, as: UTF8.self)
            let clean = html
                .replacingOccurrences(of: #"<script[\s\S]*?</script>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"<style[\s\S]*?</style>"#, with: " ", options: .regularExpression)
            let text = strip(clean)
            // 匹配「YYYY-MM-DD 星期X 汽油每吨上涨N元,柴油每吨上涨M元」或「不作调整」
            let pattern = #"(\d{4}-\d{2}-\d{2})\s*(?:(?:星期|周)[一二三四五六日天]\s*)?(汽油每吨(?:上涨|下跌)\d+(?:\.\d+)?元[,，]?柴油每吨(?:上涨|下跌)\d+(?:\.\d+)?元|不作调整)"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return cached() }
            let nsRange = NSRange(text.startIndex..., in: text)
            var rows: [OnlineOfficialRound] = []
            var seen = Set<String>()
            for m in regex.matches(in: text, range: nsRange) {
                guard let r1 = Range(m.range(at: 1), in: text), let r2 = Range(m.range(at: 2), in: text) else { continue }
                let effectiveDate = String(text[r1])
                let body = String(text[r2])
                guard seen.insert(effectiveDate).inserted else { continue }
                // 搜油价日期为生效日（窗口次日 00:00），减一天得到窗口日
                guard let eff = ymd.date(from: effectiveDate),
                      let winDate = Calendar.current.date(byAdding: .day, value: -1, to: eff) else { continue }
                let winYMD = ymd.string(from: winDate)
                if body.contains("不作调整") {
                    rows.append(OnlineOfficialRound(windowDate: winYMD, gas: 0, diesel: 0, text: "汽、柴油价格不作调整（每吨调幅不足 50 元）"))
                } else if let groups = captureGroups(body, pattern: #"汽油每吨(上涨|下跌)(\d+(?:\.\d+)?)元[,，]?柴油每吨(上涨|下跌)(\d+(?:\.\d+)?)元"#), groups.count >= 5 {
                    let gasMag = Double(groups[2]) ?? 0
                    let dieselMag = Double(groups[4]) ?? 0
                    let gas = groups[1] == "下跌" ? -gasMag : gasMag
                    let diesel = groups[3] == "下跌" ? -dieselMag : dieselMag
                    rows.append(OnlineOfficialRound(windowDate: winYMD, gas: gas, diesel: diesel, text: body))
                }
            }
            if !rows.isEmpty {
                rows.sort { $0.windowDate > $1.windowDate }
                if let encoded = try? JSONEncoder().encode(rows) {
                    UserDefaults.standard.set(encoded, forKey: cacheKey)
                }
                return rows
            }
            return cached()
        } catch {
            return cached()
        }
    }

    /// 把在线官方轮次合并进本地调价回顾（自动补齐新周期轮次；历史轮次仍以公告吨价校准）
    static func mergedRounds(for region: RegionPrices, online: [OnlineOfficialRound]) -> [AdjustmentRound] {
        let base = SampleData.rounds(for: region)
        guard !online.isEmpty else { return base }

        var baseKeys: [String] = []
        for round in base {
            if let d = chineseDate.date(from: round.date) {
                baseKeys.append(ymd.string(from: d))
            } else {
                baseKeys.append("")
            }
        }

        var result: [AdjustmentRound] = []
        for (idx, round) in base.enumerated() {
            let key = idx < baseKeys.count ? baseKeys[idx] : ""
            if let match = online.first(where: { $0.windowDate == key }) {
                let status: AdjustStatus = match.gas > 0.001 ? .up : (match.gas < -0.001 ? .down : .flat)
                let changes: [Double]? = status == .flat ? [0, 0, 0, 0] : round.changes
                result.append(AdjustmentRound(
                    no: round.no, date: round.date, weekday: round.weekday, status: status,
                    gasPerTon: match.gas, dieselPerTon: match.diesel,
                    reason: "汽、柴油（标准品）价格每吨" + describeTon(match.gas, match.diesel) + "。",
                    changes: changes
                ))
            } else {
                result.append(round)
            }
        }

        let maxBaseKey = baseKeys.max() ?? "2026-12-24"
        let newOnes = online.filter { $0.windowDate > maxBaseKey && !baseKeys.contains($0.windowDate) }
            .sorted { $0.windowDate < $1.windowDate }
        var nextNo = (result.map { $0.no }.max() ?? 25) + 1
        var extra: [AdjustmentRound] = []
        for item in newOnes {
            let dateObj = ymd.date(from: item.windowDate) ?? Date()
            let cnDate = chineseFormatter.string(from: dateObj)
            let weekday = weekdayText(from: dateObj)
            let status: AdjustStatus = item.gas > 0.001 ? .up : (item.gas < -0.001 ? .down : .flat)
            extra.append(AdjustmentRound(
                no: nextNo, date: cnDate, weekday: weekday, status: status,
                gasPerTon: item.gas, dieselPerTon: item.diesel,
                reason: "据国家发改委调价公告汇总：\(item.text)（最终以官方公告原文为准）。",
                changes: status == .flat ? [0, 0, 0, 0] : nil
            ))
            nextNo += 1
        }
        result.append(contentsOf: extra)
        return result.sorted { $0.no > $1.no }
    }

    private static func describeTon(_ gas: Double, _ diesel: Double) -> String {
        let g = Int(abs(gas).rounded())
        let d = Int(abs(diesel).rounded())
        if g == 0 && d == 0 { return "不作调整" }
        let gWord = gas >= 0 ? "上调" : "下调"
        let dWord = diesel >= 0 ? "上调" : "下调"
        if gWord == dWord { return "分别\(gWord)\(g)元、\(d)元" }
        return "汽油\(gWord)\(g)元、柴油\(dWord)\(d)元"
    }

    private static let ymd: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let chineseDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy年M月d日"
        return f
    }()

    private static let chineseFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年MM月dd日"
        return f
    }()

    private static func weekdayText(from date: Date) -> String {
        let names = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]
        let idx = Calendar.current.component(.weekday, from: date) - 1
        return names[max(0, min(6, idx))]
    }

    private static func strip(_ raw: String) -> String {
        var t = raw.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        for (k, v) in [("&nbsp;", " "), ("&amp;", "&"), ("&#160;", " ")] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func captureGroups(_ text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range) else { return nil }
        var out: [String] = []
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            if let sr = Range(r, in: text) { out.append(String(text[sr])) } else { out.append("") }
        }
        return out
    }
}
