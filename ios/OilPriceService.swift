import Foundation

/// 单省最新油价
struct OilPriceQuote {
    let province: String
    let p92: Double?
    let p95: Double?
    let p98: Double?
    let p0: Double?
    let date: String?
    let time: String?
    let source: String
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
    private static let cngoldReferer = "https://quote.cngold.org/oil/youjia.html"

    // MARK: - 单省油价（带自动换源）

    /// 依次尝试 QQSUU → xxapi → 金投网；优先采用「不早于本轮调价生效日」的新鲜数据，防止主源滞后缓存覆盖新价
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
                bestStale = (q, dateStr)
            }
        }

        // 1. QQSUU 单省主源（快，但调价落地后可能滞后数小时）
        do {
            let q = try await fetchQQSUU(province: province)
            var qDate = q.date ?? ""
            if qDate.isEmpty, let time = q.time, time.count >= 10 {
                qDate = String(time.prefix(10))
            }
            if isFresh(qDate) {
                return q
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

        // 所有源都没达到本轮生效日、但有可用价格时，退而求其次返回日期最新的一份（界面会显示对应数据日期）
        if let stale = bestStale {
            return stale.quote
        }
        throw OilPriceError.allSourcesFailed(failures)
    }

    // MARK: - 全国油价（带自动换源 + 离线快照）

    /// 依次尝试 xxapi → 金投网 → 内置快照；永远返回可用列表，`offline == true` 表示全部在线源失败
    static func fetchNationalBoard() async -> NationalPriceBoard {
        var failures: [String] = []

        do {
            let rows = try await fetchXXAPI()
            return NationalPriceBoard(
                prices: rows,
                sourceName: "xxapi 全国油价接口",
                updatedAt: latestDate(rows) ?? NationalSnapshot.date,
                offline: false,
                failures: []
            )
        } catch {
            failures.append("xxapi " + describe(error))
        }

        do {
            let rows = try await fetchCngold()
            return NationalPriceBoard(
                prices: rows,
                sourceName: "金投网数据中心",
                updatedAt: latestDate(rows) ?? NationalSnapshot.date,
                offline: false,
                failures: failures
            )
        } catch {
            failures.append("金投网 " + describe(error))
        }

        return NationalPriceBoard(
            prices: NationalSnapshot.rows,
            sourceName: "内置快照",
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

    /// 当某一源所有涨跌额都为 0（搁浅窗口）时，用内置快照补齐最近一次实际调价涨跌
    private static func enrichFlatChanges(_ rows: [NationalPrice]) -> [NationalPrice] {
        rows.map { row in
            let flat = abs(row.change92) < 0.0001 && abs(row.change95) < 0.0001
                && abs(row.change98) < 0.0001 && abs(row.change0) < 0.0001
            guard flat, let snap = NationalSnapshot.rows.first(where: { $0.region == row.region }) else {
                return row
            }
            return NationalPrice(
                region: row.region, fullName: row.fullName, date: row.date,
                p92: row.p92, p95: row.p95, p98: row.p98, p0: row.p0,
                change92: snap.change92, change95: snap.change95,
                change98: snap.change98, change0: snap.change0,
                adjustDate: snap.adjustDate
            )
        }
    }

    private static func canonicalFullName(_ raw: String, region: String) -> String {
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
