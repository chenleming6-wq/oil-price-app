import Foundation

// ApiZero 今日油价接口：匿名每天 5 次；正式使用建议配置 API Key
enum OilPriceService {
    private static let baseURL = "https://v1.apizero.cn/api/oil-price-forecast"
    private static let apiKey = "" // 如有 Key，填在这里；留空则匿名调用

    static func fetchPrice(province: String) async throws -> OilPriceResponse {
        try await request([
            "action": "price",
            "province": province
        ])
    }

    static func fetchForecast() async throws -> OilPriceResponse {
        try await request(["action": "forecast"])
    }

    private static func request(_ params: [String: String]) async throws -> OilPriceResponse {
        guard var components = URLComponents(string: baseURL) else {
            throw URLError(.badURL)
        }
        components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let decoded = try JSONDecoder().decode(OilPriceResponse.self, from: data)
        guard decoded.code == 0 else {
            throw NSError(domain: "OilPriceService", code: decoded.code, userInfo: [NSLocalizedDescriptionKey: decoded.msg])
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
    let province: String?
    let prices: [String: String]?
    let updateNote: String?
    let nextAdjustment: String?
    let crudeOil: CrudeOil?
    let nextAdjustDate: String?
    let daysRemaining: Int?
    let prediction: Prediction?

    enum CodingKeys: String, CodingKey {
        case province
        case prices
        case updateNote = "update_note"
        case nextAdjustment = "next_adjustment"
        case crudeOil = "crude_oil"
        case nextAdjustDate = "next_adjust_date"
        case daysRemaining = "days_remaining"
        case prediction
    }
}

struct CrudeOil: Codable {
    let wti: Double?
    let brent: Double?
    let wtiChange: Double?
    let brentChange: Double?
    let source: String?

    enum CodingKeys: String, CodingKey {
        case wti
        case brent
        case wtiChange = "wti_change"
        case brentChange = "brent_change"
        case source
    }
}

struct Prediction: Codable {
    let direction: String?
    let directionEmoji: String?
    let estimatedChangePerTon: Int?
    let estimatedChangePerLiter: Double?
    let confidence: String?
    let analysis: String?

    enum CodingKeys: String, CodingKey {
        case direction
        case directionEmoji = "direction_emoji"
        case estimatedChangePerTon = "estimated_change_per_ton"
        case estimatedChangePerLiter = "estimated_change_per_liter"
        case confidence
        case analysis
    }
}
