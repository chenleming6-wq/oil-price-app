import Foundation

// QQSUU 今日油价接口：免 Key、支持 CORS，返回各省 92/95/98/0 号价格
enum OilPriceService {
    private static let baseURL = "https://api.qqsuu.cn/api/dm-oilprice"

    static func fetchPrice(province: String) async throws -> OilPriceResponse {
        guard var components = URLComponents(string: baseURL) else {
            throw URLError(.badURL)
        }
        components.queryItems = [URLQueryItem(name: "prov", value: province)]
        guard let url = components.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let decoded = try JSONDecoder().decode(OilPriceResponse.self, from: data)
        guard decoded.code == 200 else {
            throw NSError(domain: "OilPriceService", code: decoded.code,
                          userInfo: [NSLocalizedDescriptionKey: decoded.msg])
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
