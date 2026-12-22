import SwiftUI

enum PriceTab {
    case detail
    case history
}

struct PriceHomeView: View {
    @State private var region = SampleData.regions[0]
    @State private var tab: PriceTab = .detail
    @State private var showRegionSheet = false
    @State private var showForecast = false
    @State private var forecastText = "2026年12月10日国内成品油价格不作调整，未调金额纳入下次调价时累加或冲抵。下一个调价窗口为 12月24日 24:00，实际结果以国家发改委公告为准。"

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 0) {
                        HeroCard(region: region, forecastText: forecastText) {
                            showRegionSheet = true
                        } onNext: {
                            showForecast = true
                        }

                        HStack(spacing: 0) {
                            PriceTabButton(title: "油价详情", active: tab == .detail) { tab = .detail }
                            PriceTabButton(title: "历史走势", active: tab == .history) { tab = .history }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 16)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .frame(height: 1)
                                .foregroundStyle(AppColor.line)
                        }

                        if tab == .detail {
                            DetailView(region: region)
                        } else {
                            HistoryView(region: region)
                        }
                    }
                    .padding(.bottom, 40)
                }
                .refreshable { await refresh() }
            }
            .task { await refresh() }
            .navigationTitle(region.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        // 首页返回占位
                    } label: {
                        Image(systemName: "chevron.left")
                            .foregroundStyle(.blue)
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(AppColor.orange)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        // 更多菜单占位
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(AppColor.orange)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(AppColor.orange, lineWidth: 1.5))
                    }
                }
            }
            .sheet(isPresented: $showRegionSheet) {
                RegionSheet(selected: region.name) { name in
                    if let picked = SampleData.regions.first(where: { $0.name == name }) {
                        region = picked
                        Task { await refresh() }
                    }
                    showRegionSheet = false
                }
                .presentationDetents([.medium])
            }
            .navigationDestination(isPresented: $showForecast) {
                ForecastView(region: region)
            }
        }
    }

    @MainActor
    private func refresh() async {
        do {
            async let priceResponse = OilPriceService.fetchPrice(province: region.name)
            async let forecastResponse = OilPriceService.fetchForecast()
            let priceData = try await priceResponse
            let forecastData = try await forecastResponse

            var updated = region
            if let prices = priceData.data?.prices {
                let nameToKey = ["92号汽油":"92", "95号汽油":"95", "98号汽油":"98", "0号柴油":"0"]

                let newPrices = region.prices.map { item -> FuelPrice in
                    guard let name = nameToKey.first(where: { $0.value == item.key })?.key,
                          let raw = prices[name],
                          let value = Self.parsePrice(raw) else { return item }
                    return FuelPrice(key: item.key, name: item.name, price: value)
                }
                var newHistory = region.history
                if !newHistory.isEmpty {
                    var last = newHistory[newHistory.count - 1]
                    for (name, idx) in [("92号汽油",0), ("95号汽油",1), ("98号汽油",2), ("0号柴油",3)] {
                        if let raw = prices[name], let value = Self.parsePrice(raw) {
                            last[idx] = value
                        }
                    }
                    newHistory[newHistory.count - 1] = last
                }

                let formatter = DateFormatter()
                formatter.dateFormat = "HH:mm"
                updated = RegionPrices(
                    name: region.name,
                    prices: newPrices,
                    updateDate: "实时获取 " + formatter.string(from: Date()),
                    nextAdjust: Self.parseNextAdjustment(priceData.data?.nextAdjustment ?? "") ?? region.nextAdjust,
                    remainDays: forecastData.data?.daysRemaining ?? region.remainDays,
                    history: newHistory
                )
            }

            region = updated

            if let prediction = forecastData.data?.prediction {
                let direction = prediction.direction ?? "未知"
                let emoji = prediction.directionEmoji ?? ""
                let ton = prediction.estimatedChangePerTon ?? 0
                let liter = prediction.estimatedChangePerLiter ?? 0
                let analysis = prediction.analysis ?? ""
                forecastText = "最新预测：\(direction) \(emoji)，预计每吨 \(ton) 元、每升 \(liter) 元。\(analysis)（来源：ApiZero 实时数据）"
            }
        } catch {
            forecastText = "获取最新数据失败，已显示最近一次数据。"
        }
    }

    private static func parsePrice(_ raw: String) -> Double? {
        Double(raw.components(separatedBy: " ").first ?? "")
    }

    private static func parseNextAdjustment(_ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "(\\d{1,2})月(\\d{1,2})日(\\d{1,2})时"),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 4 else { return nil }
        func value(at index: Int) -> String? {
            guard let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }
        guard let month = value(at: 1), let day = value(at: 2), let hour = value(at: 3) else { return nil }
        return "\(month)月\(day)日 \(hour):00"
    }
}

private struct PriceTabButton: View {
    let title: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(title)
                    .frame(maxWidth: .infinity)
                    .font(.system(size: 15, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? AppColor.orangeLight : AppColor.sub)
                    .padding(.bottom, 10)
                Rectangle()
                    .frame(height: active ? 2 : 0)
                    .foregroundStyle(AppColor.orangeLight)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct HeroCard: View {
    let region: RegionPrices
    let forecastText: String
    let onRegion: () -> Void
    let onNext: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: onRegion) {
                    HStack(spacing: 5) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 12))
                        Text(region.name)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Spacer()

                Text("生效于: \(region.updateDate)")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.9))
            }

            VStack(spacing: 2) {
                Text("92号汽油")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.92))
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("¥").font(.system(size: 24, weight: .semibold))
                    Text(region.price("92").priceText)
                        .font(.system(size: 46, weight: .bold))
                    Text("元/升")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)

            HStack(spacing: 8) {
                MiniPrice(title: "95号", value: region.price("95"))
                MiniPrice(title: "98号", value: region.price("98"))
                MiniPrice(title: "0号柴油", value: region.price("0"))
            }
            .padding(.top, 16)

            Rectangle()
                .frame(height: 1)
                .foregroundStyle(.white.opacity(0.25))
                .padding(.top, 16)

            Button(action: onNext) {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 12))
                    Text("下次调价: ")
                    Text(region.nextAdjust).fontWeight(.semibold)
                    Text("· 剩余 \(region.remainDays) 天")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12))
                }
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .padding(.top, 12)
            }
            .buttonStyle(.plain)

            Text(forecastText)
                .font(.system(size: 11))
                .lineSpacing(4)
                .foregroundStyle(.white.opacity(0.92))
                .padding(.top, 7)
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [Color(uiColor: UIColor(red: 1, green: 0.62, blue: 0.14, alpha: 1)),
                         Color(uiColor: UIColor(red: 1, green: 0.48, blue: 0, alpha: 1))],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .cornerRadius(22)
        .shadow(color: AppColor.orange.opacity(0.3), radius: 20, y: 10)
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }
}

private struct MiniPrice: View {
    let title: String
    let value: Double

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.85))
            Text("¥\(value.priceText)")
                .font(.system(size: 17, weight: .bold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(.white.opacity(0.22))
        .cornerRadius(14)
    }
}

private struct DetailView: View {
    let region: RegionPrices

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                ForEach(region.prices) { item in
                    HStack {
                        Image(systemName: "fuelpump.fill")
                            .foregroundStyle(AppColor.orangeLight)
                        Text(item.name)
                            .font(.system(size: 15))
                        Spacer()
                        Text("¥\(item.price.priceText)")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(AppColor.orangeLight)
                        Text("元/升")
                            .font(.system(size: 11))
                            .foregroundStyle(AppColor.sub)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    if item.key != region.prices.last?.key {
                        Divider().background(AppColor.line)
                    }
                }
            }
            .darkCard()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(AppColor.orangeLight)
                    Text("说明").font(.system(size: 14, weight: .semibold))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("· 本轮价格生效时间：2026-11-27 00:00（12月10日不作调整）")
                    Text("· 数据来源：国家发改委调价公告 / 搜油价 soyoujia.cn（2026-12-11 更新）")
                    Text("· 实际价格以加油站公示价格为准")
                    Text("· 油价调整周期为 10 个工作日")
                }
                .font(.system(size: 12))
                .lineSpacing(4)
                .foregroundStyle(AppColor.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .darkCard()
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }
}

private struct RegionSheet: View {
    let selected: String
    let onSelect: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("选择地区")
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 12)
                .padding(.bottom, 10)

            ForEach(SampleData.regions) { region in
                Button {
                    onSelect(region.name)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(region.name)
                            Text("92号 ¥\(region.price("92").priceText)")
                                .font(.system(size: 11))
                                .foregroundStyle(AppColor.sub)
                        }
                        Spacer()
                        if region.name == selected {
                            Image(systemName: "checkmark")
                                .foregroundStyle(AppColor.orange)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 13)
                }
                .buttonStyle(.plain)
                Divider().background(AppColor.line).padding(.leading, 20)
            }
            Spacer()
        }
        .background(AppColor.card)
    }
}
