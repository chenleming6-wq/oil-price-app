import Foundation

// QQSUU 今日油价接口：免 Key，返回各省 92/95/98/0 号价格
enum OilPriceService {
    private static let baseURL = "https://api.qqsuu.cn/api/dm-oilprice"

    /// 带重试的请求：移动网络下偶发 DNS/超时很常见，失败自动重试，避免一抖就判失败
    static func fetchPrice(province: String) async throws -> OilPriceResponse {
        var lastError: Error = URLError(.unknown)
        for attempt in 1...3 {
            do {
                return try await fetchOnce(province: province)
            } catch {
                lastError = error
                if attempt < 3 {
                    // 递增退避：0.6s / 1.2s，给网络恢复的时间
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 600_000_000)
                }
            }
        }
        throw lastError
    }

    private static func fetchOnce(province: String) async throws -> OilPriceResponse {
        guard var components = URLComponents(string: baseURL) else {
            throw URLError(.badURL)
        }
        components.queryItems = [URLQueryItem(name: "prov", value: province)]
        guard let url = components.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("OilPriceApp/1.0", forHTTPHeaderField: "User-Agent")
        // 每次都取实时数据，不用本地缓存
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(domain: "OilPriceService", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "服务器返回 HTTP \(http.statusCode)"])
        }
        let decoded = try JSONDecoder().decode(OilPriceResponse.self, from: data)
        guard decoded.code == 200 else {
            throw NSError(domain: "OilPriceService", code: decoded.code,
                          userInfo: [NSLocalizedDescriptionKey: decoded.msg])
        }
        guard decoded.data != nil else {
            throw NSError(domain: "OilPriceService", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "接口未返回价格数据"])
        }
        return decoded
    }
}

struct OilPriceResponse: Codable {
    let code: Int
    let msg: String
    let data: OilPriceData?
}

struct OilPriceData: Codable {
    let prov: String?
    let p92: String?
    let p95: String?
    let p98: String?
    let p0: String?
    let time: String?
}
