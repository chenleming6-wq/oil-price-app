import SwiftUI

struct ForecastView: View {
    let region: RegionPrices
    /// 进入页面时只算一次，避免 body 反复重算 23 轮记录（这是进入慢的主因）
    private let allRounds: [AdjustmentRound]

    @State private var filter = "全部"
    @State private var bellOn = false

    private let filters = ["全部", "上调", "下调", "搁浅"]

    init(region: RegionPrices) {
        self.region = region
        self.allRounds = SampleData.rounds(for: region)
    }

    private var filteredRounds: [AdjustmentRound] {
        filter == "全部" ? allRounds : allRounds.filter { $0.status.rawValue == filter }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ScrollView {
                // 用 LazyVStack：进入页面时只构建首屏 2~3 张卡片，不再一次性布局全部 23 轮记录
                LazyVStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 7) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(AppColor.orangeLight)
                            Text("2026年全年油价调整时间表")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text("国内成品油价格调整周期为 10 个工作日，每次调价生效时间为调价日当天 24:00（即次日零时）")
                            .font(.system(size: 12))
                            .lineSpacing(4)
                            .foregroundStyle(AppColor.sub)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .darkCard()

                    ForEach(filteredRounds) { round in
                        RoundCard(round: round)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
        }
        .navigationTitle("油价调整预测")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    ForEach(filters, id: \.self) { item in
                        Button {
                            filter = item
                        } label: {
                            Text(item)
                        }
                    }
                } label: {
                    Text(filter)
                        .font(.system(size: 15))
                        .foregroundStyle(AppColor.orange)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    bellOn.toggle()
                } label: {
                    Image(systemName: bellOn ? "bell.fill" : "bell")
                        .foregroundStyle(AppColor.orange)
                }
            }
        }
    }
}

private struct RoundCard: View {
    let round: AdjustmentRound

    private let names = ["92#", "95#", "98#", "0#"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("第\(round.no)轮")
                    .font(.system(size: 11))
                    .foregroundStyle(AppColor.orangeLight)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(AppColor.orange.opacity(0.14))
                    .cornerRadius(8)

                Spacer()

                Text("\(statusSymbol(round.status)) \(round.status.rawValue)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(statusColor(round.status))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(statusColor(round.status).opacity(0.15))
                    .cornerRadius(9)
            }

            HStack {
                Text("📅 \(round.date)")
                    .font(.system(size: 14))
                Spacer()
                Text(round.weekday)
                    .font(.system(size: 12))
                    .foregroundStyle(AppColor.sub)
            }

            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.system(size: 11))
                Text("生效时间: 24:00")
            }
            .font(.system(size: 12))
            .foregroundStyle(AppColor.sub)

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 12))
                    .foregroundStyle(AppColor.orangeLight)
                Text(round.reason)
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundStyle(Color(uiColor: UIColor(red: 0.72, green: 0.72, blue: 0.74, alpha: 1)))
                Spacer(minLength: 0)
            }

            if let changes = round.changes {
                HStack(spacing: 7) {
                    ForEach(0..<4, id: \.self) { index in
                        let change = changes[index]
                        let sign = change >= 0 ? "+" : ""
                        Text("\(names[index]) \(sign)\(change.priceText)")
                            .font(.system(size: 11))
                            .foregroundStyle(change >= 0 ? Color(uiColor: UIColor(red: 1, green: 0.48, blue: 0.44, alpha: 1)) : AppColor.green)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background((change >= 0 ? AppColor.red : AppColor.green).opacity(0.12))
                            .cornerRadius(8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .darkCard()
    }

    private func statusColor(_ status: AdjustStatus) -> Color {
        switch status {
        case .up: return AppColor.red
        case .down: return AppColor.green
        case .flat: return AppColor.sub
        }
    }

    private func statusSymbol(_ status: AdjustStatus) -> String {
        switch status {
        case .up: return "↑"
        case .down: return "↓"
        case .flat: return "●"
        }
    }
}
