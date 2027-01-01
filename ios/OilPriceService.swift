import Foundation

/// 单省最新油价
struct OilPriceQuote: Codable {
    let province: String
    let p92: Double?
    let p95: Double?
    let p98: Double?
    let p0: Double?
    let date: String?
    let time: String?
    var source: String
    /// 最近一次实际调价涨跌额（仅全国接口源提供；QQSUU 为 nil 时沿用原值）
    var change92: Double? = nil
    var change95: Double? = nil
    var change98: Double? = nil
    var change0: Double? = nil
}

/// 全国油价面板数据
struct NationalPriceBoard {
    let prices: [NationalPrice]
    let sourceName: String
    let updatedAt: String
    let offline: Bool
    /// 在线数据源失败的明细（用于提示，离线快照不显示为失败）
    let failures: [String]
}

enum OilPriceError: LocalizedError {
    case http(Int)
    case api(code: Int, message: String)
    case badPayload(String)
    case allSourcesFailed([String])

    var errorDescription: String? {
        switch self {
        case .http(let code):
            return "服务器返回 HTTP \(code)"
        case .api(let code, let message):
            return "接口异常（\(code)）：\(message)"
        case .badPayload(let name):
            return "\(name)返回数据格式异常"
        case .allSourcesFailed(let details):
            return "所有数据源均失败（" + details.joined(separator: "；") + "）"
        }
    }
}

/// 多源油价服务：
/// - 单省油价：QQSUU（主）→ xxapi 全国接口 → 金投网数据中心
/// - 全国列表：xxapi → 金投网数据中心 → 内置 31 省快照
enum OilPriceService {
    static let qqsuuURL = "https://api.qqsuu.cn/api/dm-oilprice"
    static let xxapiURL = "https://v2.xxapi.cn/api/oilPrice"
    static let cngoldURL = "https://datacenter.cngold.org/city_oil/all_price_by_year/"
    static let autohomeURL = "https://www.autohome.com.cn/oil"
    private static let cngoldReferer = "https://quote.cngold.org/oil/youjia.html"

    private struct CachedBoard: Codable {
        let prices: [NationalPrice]
        let sourceName: String
        let updatedAt: String
    }
    private static let boardCacheKey = "nationalBoardCache.v1"
    private static func quoteCacheKey(_ short: String) -> String { "oilQuoteCache.v1." + short }

    /// 读取某省最近一次成功联网获取的真实油价（非写死快照）
    static func cachedQuote(province: String) -> OilPriceQuote? {
        let short = ProvinceDirectory.shortName(province)
        guard let data = UserDefaults.standard.data(forKey: quoteCacheKey(short)) else { return nil }
        return try? JSONDecoder().decode(OilPriceQuote.self, from: data)
    }

    private static func saveQuote(_ q: OilPriceQuote) {
        let short = ProvinceDirectory.shortName(q.province)
        if let data = try? JSONEncoder().encode(q) {
            UserDefaults.standard.set(data, forKey: quoteCacheKey(short))
        }
    }

    private static func quoteDate(_ q: OilPriceQuote) -> String {
        if let d = q.date, !d.isEmpty { return d }
        if let t = q.time, t.count >= 10 { return String(t.prefix(10)) }
        return ""
    }

    private static func fillChanges(_ q: OilPriceQuote) -> OilPriceQuote {
        let short = ProvinceDirectory.shortName(q.province)
        guard let remembered = ChangeMemory.values(for: short), remembered.count == 4 else { return q }
        var copy = q
        if copy.change92 == nil { copy.change92 = remembered[0] }
        if copy.change95 == nil { copy.change95 = remembered[1] }
        if copy.change98 == nil { copy.change98 = remembered[2] }
        if copy.change0 == nil { copy.change0 = remembered[3] }
        return copy
    }

    // MARK: - 单省油价（带自动换源）

    /// 依次尝试 QQSUU → xxapi → 金投网 → 汽车之家；优先采用「不早于本轮调价生效日」的新鲜数据。
    /// 所有源失败时回退最近一次成功联网的本地缓存（保留原数据日期并标注缓存），不使用写死价格充数。
    static func fetchPrice(province: String) async throws -> OilPriceQuote {
        var failures: [String] = []
        let short = ProvinceDirectory.shortName(province)
        let minFreshDate = AdjustCalendar.latestEffectiveDateString()
        var bestStale: (quote: OilPriceQuote, date: String)? = nil

        func isFresh(_ dateStr: String) -> Bool {
            return dateStr.isEmpty || dateStr >= minFreshDate
        }

        func considerStale(_ q: OilPriceQuote, dateStr: String) {
            if bestStale == nil || dateStr > bestStale!.date {
                bestStale = (fillChanges(q), dateStr)
            }
        }

        // 1. QQSUU 单省主源（快，但调价落地后可能滞后数小时）
        do {
            let q = try await fetchQQSUU(province: province)
            let qDate = quoteDate(q)
            if isFresh(qDate) {
                if ChangeMemory.values(for: short) == nil,
                   let xxRows = try? await fetchXXAPI(),
                   let xxRow = xxRows.first(where: { $0.region == short }) {
                    ChangeMemory.record(region: short, values: [xxRow.change92, xxRow.change95, xxRow.change98, xxRow.change0])
                }
                let enriched = fillChanges(q)
                saveQuote(enriched)
                ChangeMemory.record(region: short, values: [q.change92, q.change95, q.change98, q.change0])
                return enriched
            }
            failures.append("QQSUU 数据日期 \(qDate) 早于本轮生效日 \(minFreshDate)，已跳过旧缓存")
            considerStale(q, dateStr: qDate)
        } catch {
            failures.append("QQSUU " + describe(error))
        }

        // 2. xxapi 全国油价接口（含日期与涨跌额）
        do {
            let rows = try await fetchXXAPI()
            if let row = rows.first(where: { $0.region == short }) {
                let q = quote(from: row, source: "xxapi 全国油价接口")
                if isFresh(row.date) {
                    saveQuote(q)
                    ChangeMemory.record(region: short, values: [q.change92, q.change95, q.change98, q.change0])
                    return q
                }
                failures.append("xxapi 数据日期 \(row.date) 早于本轮生效日 \(minFreshDate)")
                considerStale(q, dateStr: row.date)
            } else {
                failures.append("xxapi 未找到\(short)数据")
            }
        } catch {
            failures.append("xxapi " + describe(error))
        }

        // 3. 金投网数据中心（历史最新日期）
        do {
            let rows = try await fetchCngold()
            if let row = rows.first(where: { $0.region == short }) {
                let q = quote(from: row, source: "金投网数据中心")
                if isFresh(row.date) {
                    saveQuote(q)
                    ChangeMemory.record(region: short, values: [q.change92, q.change95, q.change98, q.change0])
                    return q
                }
                failures.append("金投网 数据日期 \(row.date) 早于本轮生效日 \(minFreshDate)")
                considerStale(q, dateStr: row.date)
            } else {
                failures.append("金投网 未找到\(short)数据")
            }
        } catch {
            failures.append("金投网 " + describe(error))
        }

        // 4. 汽车之家实时油价（独立来源，31 省含数据日期）
        do {
            let rows = try await fetchAutohome()
            if let row = rows.first(where: { $0.region == short }) {
                let q = fillChanges(quote(from: row, source: "汽车之家油价"))
                if isFresh(row.date) {
                    saveQuote(q)
                    return q
                }
                failures.append("汽车之家 数据日期 \(row.date) 早于本轮生效日 \(minFreshDate)")
                considerStale(q, dateStr: row.date)
            } else {
                failures.append("汽车之家 未找到\(short)数据")
            }
        } catch {
            failures.append("汽车之家 " + describe(error))
        }

        // 所有在线源都没达到本轮生效日：比较「最新联网旧日期数据」与「上次成功联网缓存」，取日期更新的一份
        if let stale = bestStale {
            let staleDate = stale.date.isEmpty ? quoteDate(stale.quote) : stale.date
            if let cached = cachedQuote(province: short) {
                let cachedDate = quoteDate(cached)
                if cachedDate > staleDate {
                    return fillChanges(cached)
                }
            }
            saveQuote(stale.quote)
            return stale.quote
        }

        // 全部在线源网络失败：回退最近一次成功联网缓存（保留原数据时间/日期，来源标注缓存）
        if let cached = cachedQuote(province: short) {
            var marked = cached
            marked.source = cached.source + "（本地缓存）"
            return fillChanges(marked)
        }
        throw OilPriceError.allSourcesFailed(failures)
    }

    // MARK: - 全国油价（带自动换源 + 最近一次联网缓存）

    /// 依次尝试 xxapi → 金投网 → 汽车之家；优先新鲜数据；全部失败时回退最近一次成功联网的全国缓存
    static func fetchNationalBoard() async -> NationalPriceBoard {
        var failures: [String] = []
        let minFreshDate = AdjustCalendar.latestEffectiveDateString()
        var bestStale: (rows: [NationalPrice], source: String, date: String)? = nil

        func handle(rows: [NationalPrice], source: String) -> NationalPriceBoard? {
            let date = latestDate(rows) ?? ""
            if !date.isEmpty && date >= minFreshDate {
                let board = NationalPriceBoard(
                    prices: rows, sourceName: source, updatedAt: date,
                    offline: false, failures: failures
                )
                if let encoded = try? JSONEncoder().encode(CachedBoard(prices: rows, sourceName: source, updatedAt: date)) {
                    UserDefaults.standard.set(encoded, forKey: boardCacheKey)
                }
                // 顺便记忆非搁浅涨跌
                for row in rows {
                    if abs(row.change92) > 0.0001 {
                        ChangeMemory.record(region: row.region, values: [row.change92, row.change95, row.change98, row.change0])
                    }
                }
                return board
            }
            failures.append("\(source) 数据日期 \(date.isEmpty ? "未知" : date) 早于本轮生效日 \(minFreshDate)")
            if bestStale == nil || date > bestStale!.date {
                bestStale = (rows, source, date)
            }
            return nil
        }

        do {
            if let board = handle(rows: try await fetchXXAPI(), source: "xxapi 全国油价接口") { return board }
        } catch {
            failures.append("xxapi " + describe(error))
        }

        do {
            if let board = handle(rows: try await fetchCngold(), source: "金投网数据中心") { return board }
        } catch {
            failures.append("金投网 " + describe(error))
        }

        do {
            if let board = handle(rows: try await fetchAutohome(), source: "汽车之家油价") { return board }
        } catch {
            failures.append("汽车之家 " + describe(error))
        }

        // 在线源均过期或失败：优先返回最近一次成功联网缓存（若比本轮 stale 结果更新或在线全失败）
        if let data = UserDefaults.standard.data(forKey: boardCacheKey),
           let cached = try? JSONDecoder().decode(CachedBoard.self, from: data) {
            if let stale = bestStale, !stale.date.isEmpty, stale.date >= cached.updatedAt {
                return NationalPriceBoard(
                    prices: stale.rows, sourceName: stale.source + "（日期略滞后）",
                    updatedAt: stale.date, offline: true, failures: failures
                )
            }
            return NationalPriceBoard(
                prices: cached.prices,
                sourceName: "本地缓存·" + cached.sourceName,
                updatedAt: cached.updatedAt, offline: true, failures: failures
            )
        }

        if let stale = bestStale {
            return NationalPriceBoard(
                prices: stale.rows, sourceName: stale.source, updatedAt: stale.date,
                offline: true, failures: failures
            )
        }

        // 极端情况：首次启动完全无网且无任何缓存，才展示历史离线快照并明确标注
        return NationalPriceBoard(
            prices: NationalSnapshot.rows,
            sourceName: "历史离线快照（非实时）",
            updatedAt: NationalSnapshot.date,
            offline: true,
            failures: failures
        )
    }

    // MARK: - QQSUU（主源：单省实时价）

    private static func fetchQQSUU(province: String) async throws -> OilPriceQuote {
        var lastError: Error = URLError(.unknown)
        for attempt in 1...2 {
            do {
                return try await fetchQQSUUOnce(province: province)
            } catch {
                lastError = error
                if attempt < 2 {
                    // 短暂退避后重试一次
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }
        throw lastError
    }

    private static func fetchQQSUUOnce(province: String) async throws -> OilPriceQuote {
        guard var components = URLComponents(string: qqsuuURL) else {
            throw URLError(.badURL)
        }
        components.queryItems = [URLQueryItem(name: "prov", value: province)]
        guard let url = components.url else { throw URLError(.badURL) }

        let request = makeRequest(url: url, timeout: 8)
        let obj = try await requestJSON(request)
        guard let root = obj as? [String: Any] else { throw OilPriceError.badPayload("QQSUU") }

        let code = intValue(root["code"])
        guard code == 200 else {
            throw OilPriceError.api(code: code ?? -1, message: stringValue(root["msg"]) ?? "接口异常")
        }
        guard let data = root["data"] as? [String: Any] else { throw OilPriceError.badPayload("QQSUU") }

        let p92 = positive(numberValue(data["p92"]))
        let p95 = positive(numberValue(data["p95"]))
        let p98 = positive(numberValue(data["p98"]))
        let p0 = positive(numberValue(data["p0"]))
        guard p92 != nil || p95 != nil || p98 != nil || p0 != nil else {
            throw OilPriceError.badPayload("QQSUU")
        }

        return OilPriceQuote(
            province: province, p92: p92, p95: p95, p98: p98, p0: p0,
            date: nil, time: stringValue(data["time"]), source: "QQSUU 公开油价接口"
        )
    }

    // MARK: - xxapi（备用源 1：全国 31 省最新价）

    private static func fetchXXAPI() async throws -> [NationalPrice] {
        let request = makeRequest(url: xxapiURL, timeout: 10)
        let obj = try await requestJSON(request)
        guard let root = obj as? [String: Any] else { throw OilPriceError.badPayload("xxapi") }

        let code = intValue(root["code"])
        guard code == 200 else {
            throw OilPriceError.api(code: code ?? -1, message: stringValue(root["msg"]) ?? "接口异常")
        }
        guard let list = root["data"] as? [[String: Any]] else { throw OilPriceError.badPayload("xxapi") }

        var rows: [NationalPrice] = []
        for item in list {
            guard let rawName = stringValue(item["regionName"]) else { continue }
            let region = ProvinceDirectory.shortName(rawName)
            guard let p92 = positive(numberValue(item["n92"])) else { continue }
            rows.append(NationalPrice(
                region: region,
                fullName: canonicalFullName(rawName, region: region),
                date: stringValue(item["date"]) ?? "",
                p92: p92,
                p95: positive(numberValue(item["n95"])) ?? 0,
                p98: positive(numberValue(item["n98"])) ?? 0,
                p0: positive(numberValue(item["n0"])) ?? 0,
                change92: numberValue(item["n92Change"]) ?? 0,
                change95: numberValue(item["n95Change"]) ?? 0,
                change98: numberValue(item["n98Change"]) ?? 0,
                change0: numberValue(item["n0Change"]) ?? 0,
                adjustDate: ""
            ))
        }
        guard rows.count >= 20 else { throw OilPriceError.badPayload("xxapi") }

        // xxapi 只有当轮涨跌（12-11 搁浅为 0），补上内置快照里最近一次实际调价涨跌
        return ProvinceDirectory.sorted(enrichFlatChanges(rows))
    }

    // MARK: - 汽车之家（备用源 3：__NEXT_DATA__ 内 31 省实时价与日期）

    private static func fetchAutohome() async throws -> [NationalPrice] {
        guard let url = URL(string: autohomeURL) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 12)
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await send(request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw OilPriceError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        let html = String(decoding: data, as: UTF8.self)
        guard let jsonText = extractNextData(html) else { throw OilPriceError.badPayload("汽车之家") }
        guard let jsonData = jsonText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any],
              let baseData = pageProps["baseData"] as? [String: Any],
              let oilInfo = baseData["oilPriceInfo"] as? [String: Any],
              let list = oilInfo["oilPrices"] as? [[String: Any]] else {
            throw OilPriceError.badPayload("汽车之家")
        }

        var rows: [NationalPrice] = []
        for item in list {
            guard let rawName = stringValue(item["provinceName"]),
                  let p92 = positive(numberValue(item["oilPrice92"])) else { continue }
            let region = ProvinceDirectory.shortName(rawName)
            rows.append(NationalPrice(
                region: region,
                fullName: canonicalFullName(rawName, region: region),
                date: stringValue(item["dateTime"]) ?? "",
                p92: p92,
                p95: positive(numberValue(item["oilPrice95"])) ?? 0,
                p98: positive(numberValue(item["oilPrice98"])) ?? 0,
                p0: positive(numberValue(item["oilPrice0"])) ?? 0,
                change92: 0, change95: 0, change98: 0, change0: 0,
                adjustDate: ""
            ))
        }
        guard rows.count >= 20 else { throw OilPriceError.badPayload("汽车之家") }
        return ProvinceDirectory.sorted(enrichFlatChanges(rows))
    }

    private static func extractNextData(_ html: String) -> String? {
        let pattern = #"<script[^>]*id=["']__NEXT_DATA__["'][^>]*>([\s\S]*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              let r = Range(match.range(at: 1), in: html) else { return nil }
        return String(html[r])
    }

    // MARK: - 金投网（备用源 2：全国 31 省历史，取每组最新日期）

    private static func fetchCngold() async throws -> [NationalPrice] {
        let request = makeRequest(url: cngoldURL, timeout: 15, referer: cngoldReferer)
        let obj = try await requestJSON(request)
        guard let root = obj as? [String: Any] else { throw OilPriceError.badPayload("金投网") }

        let code = intValue(root["returnCode"])
        guard code == 0 else {
            throw OilPriceError.api(code: code ?? -1, message: stringValue(root["message"]) ?? "接口异常")
        }
        guard let list = root["data"] as? [[String: Any]] else { throw OilPriceError.badPayload("金投网") }

        var grouped: [String: [[String: Any]]] = [:]
        for item in list {
            guard let rawName = stringValue(item["regionName"]),
                  stringValue(item["date"]) != nil else { continue }
            let region = ProvinceDirectory.shortName(rawName)
            grouped[region, default: []].append(item)
        }

        var rows: [NationalPrice] = []
        for (region, items) in grouped {
            let ordered = items.sorted {
                (stringValue($0["date"]) ?? "") < (stringValue($1["date"]) ?? "")
            }
            guard let latest = ordered.last,
                  let p92 = positive(numberValue(latest["n92"])) else { continue }
            // 最近一次「实际调价」（涨跌额非 0）的记录，用于展示本轮涨跌
            let changed = ordered.last(where: { abs(numberValue($0["n92Change"]) ?? 0) > 0.0001 }) ?? latest
            rows.append(NationalPrice(
                region: region,
                fullName: canonicalFullName(stringValue(latest["regionName"]) ?? region, region: region),
                date: stringValue(latest["date"]) ?? "",
                p92: p92,
                p95: positive(numberValue(latest["n95"])) ?? 0,
                p98: positive(numberValue(latest["n98"])) ?? 0,
                p0: positive(numberValue(latest["n0"])) ?? 0,
                change92: numberValue(changed["n92Change"]) ?? 0,
                change95: numberValue(changed["n95Change"]) ?? 0,
                change98: numberValue(changed["n98Change"]) ?? 0,
                change0: numberValue(changed["n0Change"]) ?? 0,
                adjustDate: stringValue(changed["date"]) ?? ""
            ))
        }
        guard rows.count >= 20 else { throw OilPriceError.badPayload("金投网") }
        return ProvinceDirectory.sorted(rows)
    }

    // MARK: - 工具

    private static func quote(from row: NationalPrice, source: String) -> OilPriceQuote {
        OilPriceQuote(
            province: row.region,
            p92: positive(row.p92), p95: positive(row.p95),
            p98: positive(row.p98), p0: positive(row.p0),
            date: row.date.isEmpty ? nil : row.date,
            time: nil,
            source: source,
            change92: row.change92, change95: row.change95,
            change98: row.change98, change0: row.change0
        )
    }

    /// 当某一源所有涨跌额都为 0（搁浅窗口）时，用实时记忆的非搁浅涨跌补齐（不写死数值）
    private static func enrichFlatChanges(_ rows: [NationalPrice]) -> [NationalPrice] {
        rows.map { row in
            let flat = abs(row.change92) < 0.0001 && abs(row.change95) < 0.0001
                && abs(row.change98) < 0.0001 && abs(row.change0) < 0.0001
            guard flat, let mem = ChangeMemory.values(for: row.region), mem.count == 4 else {
                return row
            }
            return NationalPrice(
                region: row.region, fullName: row.fullName, date: row.date,
                p92: row.p92, p95: row.p95, p98: row.p98, p0: row.p0,
                change92: mem[0], change95: mem[1],
                change98: mem[2], change0: mem[3],
                adjustDate: row.adjustDate
            )
        }
    }

    private static func canonicalFullName(_ raw: String, region: String) -> String {
        // 地区全称只是行政区名称映射（非价格数据），复用目录映射；找不到则用接口原名
        if let hit = NationalSnapshot.rows.first(where: { $0.region == region }) {
            return hit.fullName
        }
        return raw
    }

    private static func latestDate(_ rows: [NationalPrice]) -> String? {
        rows.map { $0.date }.filter { !$0.isEmpty }.max()
    }

    private static func makeRequest(url: String, timeout: TimeInterval, referer: String? = nil) -> URLRequest {
        let target = URL(string: url) ?? URL(string: "https://api.qqsuu.cn")!
        var request = URLRequest(
            url: target,
            cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: timeout
        )
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 OilPriceApp/1.0",
            forHTTPHeaderField: "User-Agent"
        )
        if let referer {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        return request
    }

    private static func makeRequest(url: URL, timeout: TimeInterval) -> URLRequest {
        makeRequest(url: url.absoluteString, timeout: timeout)
    }

    /// 用非结构化 `Task` 包裹网络请求：SwiftUI 的 `.refreshable` 取消任务时不会连带取消请求
    /// （之前下拉刷新报 “QQSUU cancelled / xxapi cancelled / 金投网 cancelled” 就是这个原因）
    private static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let task = Task {
            try await URLSession.shared.data(for: request)
        }
        return try await task.value
    }

    private static func requestJSON(_ request: URLRequest) async throws -> Any {
        let (data, response) = try await send(request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200...299).contains(http.statusCode) else {
            throw OilPriceError.http(http.statusCode)
        }
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw OilPriceError.badPayload("服务器")
        }
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value > 0 else { return nil }
        return value
    }

    private static func numberValue(_ any: Any?) -> Double? {
        if let number = any as? NSNumber { return number.doubleValue }
        if let value = any as? Double { return value }
        if let value = any as? Int { return Double(value) }
        if let text = any as? String {
            return Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let value = any as? Int { return value }
        if let value = any as? Double { return Int(value) }
        if let text = any as? String {
            return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func stringValue(_ any: Any?) -> String? {
        if let text = any as? String { return text }
        if let number = any as? NSNumber { return number.stringValue }
        return nil
    }

    /// 把网络错误转成可读中文原因
    static func describe(_ error: Error) -> String {
        if let e = error as? OilPriceError {
            return e.errorDescription ?? "接口异常"
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled: return "请求被系统取消，请重试"
            case .timedOut: return "连接超时"
            case .notConnectedToInternet: return "无网络连接"
            case .cannotFindHost, .cannotConnectToHost: return "无法连接服务器"
            case .networkConnectionLost: return "网络连接中断"
            case .secureConnectionFailed, .serverCertificateUntrusted: return "安全连接失败"
            default: return urlError.localizedDescription
            }
        }
        return error.localizedDescription
    }
}
