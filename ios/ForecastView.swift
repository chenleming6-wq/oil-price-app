import SwiftUI

struct ForecastView: View {
    /// 当前地区数据（下拉刷新成功后更新为最新价格）
    @State private var liveRegion: RegionPrices
    /// 调价轮次，进入页面时只算一次；刷新拿到新价格后重算
    @State private var rounds: [AdjustmentRound]

    @State private var filter = "全部"
    @State private var bellOn = false
    @State private var isRefreshing = false
    @State private var hud: HUDMessage?

    private let filters = ["全部", "上调", "下调", "搁浅"]

    init(region: RegionPrices) {
        _liveRegion = State(initialValue: region)
        _rounds = State(initialValue: SampleData.rounds(for: region))
    }

    private var filteredRounds: [AdjustmentRound] {
        filter == "全部" ? rounds : rounds.filter { $0.status.rawValue == filter }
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
                                .foregroundColor(AppColor.orangeLight)
                            Text("2026年全年油价调整时间表")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text("国内成品油价格调整周期为 10 个工作日，每次调价生效时间为调价日当天 24:00（即次日零时）")
                            .font(.system(size: 12))
                            .lineSpacing(4)
                            .foregroundColor(AppColor.sub)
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
            .compatRefreshable {
                // 与首页一致：用非结构化任务执行刷新，避免下拉手势结束时系统取消刷新任务
                let work = Task { @MainActor in
                    await refresh(showHUD: true)
                }
                await work.value
            }

            if let hud {
                ForecastHUDView(message: hud)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .compatAnimation(.spring(response: 0.28, dampingFraction: 0.82), value: hud)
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
                        .foregroundColor(AppColor.orange)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    bellOn.toggle()
                } label: {
                    Image(systemName: bellOn ? "bell.fill" : "bell")
                        .foregroundColor(AppColor.orange)
                }
            }
        }
    }

    // MARK: - 下拉刷新

    @MainActor
    private func refresh(showHUD: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            // 自动换源：QQSUU 主源 → xxapi → 金投网
            let quote = try await OilPriceService.fetchPrice(province: liveRegion.name)

            let keyToValue: [String: Double?] = [
                "92": quote.p92,
                "95": quote.p95,
                "98": quote.p98,
                "0": quote.p0
            ]
            guard keyToValue.values.contains(where: { $0 != nil }) else {
                if showHUD { presentHUD(success: false) }
                return
            }

            let newPrices = liveRegion.prices.map { item -> FuelPrice in
                guard let value = keyToValue[item.key] ?? nil else { return item }
                return FuelPrice(key: item.key, name: item.name, price: value)
            }
            var newHistory = liveRegion.history
            if !newHistory.isEmpty {
                var last = newHistory[newHistory.count - 1]
                for (key, idx) in [("92", 0), ("95", 1), ("98", 2), ("0", 3)] {
                    if let value = keyToValue[key] ?? nil { last[idx] = value }
                }
                newHistory[newHistory.count - 1] = last
            }

            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            let schedule = AdjustCalendar.current()
            let updated = RegionPrices(
                name: liveRegion.name,
                prices: newPrices,
                updateDate: "实时获取 " + formatter.string(from: Date()),
                nextAdjust: schedule.nextAdjust,
                remainDays: schedule.remainDays,
                history: newHistory
            )
            liveRegion = updated
            rounds = SampleData.rounds(for: updated)
            if showHUD { presentHUD(success: true) }
        } catch {
            if showHUD { presentHUD(success: false) }
        }
    }

    /// 弹出刷新结果 HUD，1.6 秒后自动消失
    @MainActor
    private func presentHUD(success: Bool) {
        let msg = HUDMessage(success: success, text: success ? "刷新成功" : "刷新失败")
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            hud = msg
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if hud?.id == msg.id {
                withAnimation(.easeOut(duration: 0.2)) { hud = nil }
            }
        }
    }
}

/// 黑色圆角 HUD：白色圆形对勾/叉 + 文案（与首页刷新提示一致）
private struct ForecastHUDView: View {
    let message: HUDMessage

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: message.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 44, weight: .regular))
                .foregroundColor(.white)
            Text(message.text)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 34)
        .background(Color.black.opacity(0.86))
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
        .padding(.horizontal, 30)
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
                    .foregroundColor(AppColor.orangeLight)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(AppColor.orange.opacity(0.14))
                    .cornerRadius(8)

                Spacer()

                Text("\(statusSymbol(round.status)) \(round.status.rawValue)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(statusColor(round.status))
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
                    .foregroundColor(AppColor.sub)
            }

            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.system(size: 11))
                Text("生效时间: 24:00")
            }
            .font(.system(size: 12))
            .foregroundColor(AppColor.sub)

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.orangeLight)
                Text(round.reason)
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundColor(Color(red: 0.72, green: 0.72, blue: 0.74))
                Spacer(minLength: 0)
            }

            if let changes = round.changes {
                HStack(spacing: 7) {
                    ForEach(0..<4, id: \.self) { index in
                        let change = changes[index]
                        let sign = change >= 0 ? "+" : ""
                        Text("\(names[index]) \(sign)\(change.priceText)")
                            .font(.system(size: 11))
                            .foregroundColor(change >= 0 ? Color(red: 1, green: 0.48, blue: 0.44) : AppColor.green)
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
