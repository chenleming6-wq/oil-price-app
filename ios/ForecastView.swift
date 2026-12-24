import SwiftUI

struct ForecastView: View {
    @State private var liveRegion: RegionPrices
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

    private var counts: (up: Int, down: Int, flat: Int) {
        var up = 0
        var down = 0
        var flat = 0
        for item in rounds {
            switch item.status {
            case .up: up += 1
            case .down: down += 1
            case .flat: flat += 1
            }
        }
        return (up, down, flat)
    }

    var body: some View {
        ZStack {
            AppColor.bg.ignoresSafeArea()
            ScrollView {
                content
            }
            .compatRefreshable {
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
        .toolbar { toolbarContent }
    }

    private var content: some View {
        LazyVStack(spacing: 12) {
            if let forecast = SampleData.activeForecast() {
                ForecastHeroCard(forecast: forecast, region: liveRegion)
            } else {
                ForecastPendingCard()
            }
            sectionHeader
            ForEach(filteredRounds) { round in
                RoundCard(round: round)
            }
            if filteredRounds.isEmpty {
                Text("暂无该类型记录")
                    .font(.system(size: 13))
                    .foregroundColor(AppColor.sub)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .darkCard()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 40)
    }

    private var sectionHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("历次调价回顾")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(AppColor.text)
                Spacer()
                Text("2026年 · 第1~\(rounds.count)轮")
                    .font(.system(size: 11))
                    .foregroundColor(AppColor.sub)
            }
            Text("\(counts.up)涨 \(counts.down)跌 \(counts.flat)搁浅 · 来源：国家发改委公告（标准品每吨调整额）")
                .font(.system(size: 11))
                .foregroundColor(AppColor.orangeLight)
            Text("调价周期 10 个工作日，生效时间为调价日当天 24:00；下拉刷新可更新最新油价并重算本省预计价。")
                .font(.system(size: 11))
                .lineSpacing(3)
                .foregroundColor(AppColor.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
        .padding(.top, 4)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Menu {
                ForEach(filters, id: \.self) { item in
                    Button(item) { filter = item }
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

    @MainActor
    private func refresh(showHUD: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let quote = try await OilPriceService.fetchPrice(province: liveRegion.name)
            let keyToValue: [String: Double?] = [
                "92": quote.p92, "95": quote.p95, "98": quote.p98, "0": quote.p0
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

private func statusColor(_ status: AdjustStatus) -> Color {
    switch status {
    case .up: return AppColor.up
    case .down: return AppColor.down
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

// MARK: - 下一轮调价预测主卡片

private struct ForecastHeroCard: View {
    let forecast: AdjustmentForecast
    let region: RegionPrices

    @State private var now = Date()
    private let countdownTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var schedule: (nextAdjust: String, remainDays: Int) {
        AdjustCalendar.current(from: now)
    }

    private var tone: Color { statusColor(forecast.status) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            resultBlock
            retailBlock
            Divider().background(AppColor.line)
            rateBlock
            predictedBox
            trendBlock
            basisBlock
            summaryBox
            footerView
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .onReceive(countdownTimer) { date in
            now = date
        }
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(
                    gradient: Gradient(colors: [tone.opacity(0.18), AppColor.card]),
                    startPoint: .top,
                    endPoint: .bottom
                ))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(tone.opacity(0.28), lineWidth: 1)
        )
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                Text("第\(forecast.roundNo)轮 · 预测")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(AppColor.orangeLight)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(AppColor.orange.opacity(0.16))
            .cornerRadius(8)

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                Image(systemName: "clock")
                    .font(.system(size: 11))
                Text(AdjustCalendar.remainBadgeText(from: now))
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(AppColor.orangeLight)
        }
    }

    private var resultBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("下一轮调价窗口 · \(forecast.windowText)")
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.sub)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(statusSymbol(forecast.status))
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundColor(tone)
                    Text("预计\(forecast.status.rawValue)")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(AppColor.text)
                    Spacer(minLength: 0)
                    Text("机构测算")
                        .font(.system(size: 10))
                        .foregroundColor(AppColor.sub)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(AppColor.chip)
                        .cornerRadius(6)
                }
            }
            HStack(spacing: 10) {
                tonBlock(title: "汽油（标准品）", value: forecast.gasPerTon)
                tonBlock(title: "柴油（标准品）", value: forecast.dieselPerTon)
            }
            Text("\(forecast.gasRangeText) · \(forecast.dieselRangeText)")
                .font(.system(size: 11))
                .foregroundColor(AppColor.sub)
        }
    }

    private func tonBlock(title: String, value: Double) -> some View {
        let positive = value >= 0
        let color = positive ? AppColor.up : AppColor.down
        let number = String(format: "%+.0f", value)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(AppColor.sub)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(number)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(color)
                Text("元/吨")
                    .font(.system(size: 11))
                    .foregroundColor(AppColor.sub)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppColor.chip)
        .cornerRadius(12)
    }

    private var retailBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("折合升价（预计）")
                .font(.system(size: 11))
                .foregroundColor(AppColor.sub)
            HStack(spacing: 7) {
                ForEach(forecast.retail) { item in
                    retailChip(item)
                }
            }
        }
    }

    private func retailChip(_ item: ForecastRetailChange) -> some View {
        let positive = item.value >= 0
        let color = positive ? AppColor.up : AppColor.down
        let arrow = positive ? "↑" : "↓"
        return Text("\(item.name) \(arrow)\(abs(item.value).priceText)元/升")
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(color.opacity(0.13))
            .cornerRadius(8)
    }

    private var rateBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                metric(title: "三地原油变化率", value: String(format: "%+.2f%%", forecast.changeRate), color: tone)
                metric(title: "周期原油均价", value: "$\(forecast.crudeAverage.priceText)", color: AppColor.text)
                metric(title: "计价周期", value: "\(forecast.progressedDays)/\(forecast.totalDays) 个工作日", color: AppColor.text)
            }
            ProgressView(value: forecast.progress, total: 1.0)
                .progressViewStyle(LinearProgressViewStyle(tint: tone))
        }
    }

    private func metric(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(AppColor.sub)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var predictedBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(region.name) · 调价后预计价")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(AppColor.text)
                Spacer()
                Text("按当前价 + 预计升价变化测算")
                    .font(.system(size: 10))
                    .foregroundColor(AppColor.sub)
            }
            HStack(alignment: .top, spacing: 0) {
                ForEach(forecast.retail) { item in
                    predictedColumn(item)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColor.chip)
        .cornerRadius(12)
    }

    private func predictedColumn(_ item: ForecastRetailChange) -> some View {
        let current = region.price(item.key)
        let predicted = current > 0 ? current + item.value : 0
        let positive = item.value >= 0
        let color = positive ? AppColor.up : AppColor.down
        return VStack(spacing: 3) {
            Text(item.name)
                .font(.system(size: 11))
                .foregroundColor(AppColor.sub)
            Text(predicted > 0 ? "¥\(predicted.priceText)" : "—")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(color)
            Text(current > 0 ? "现价 ¥\(current.priceText)" : "暂无现价")
                .font(.system(size: 10))
                .foregroundColor(AppColor.sub)
        }
        .frame(maxWidth: .infinity)
    }

    private var trendBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("本轮预测幅度走势")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(AppColor.text)
                Spacer()
                Text("单位：元/吨 · 负数为预计下调")
                    .font(.system(size: 10))
                    .foregroundColor(AppColor.sub)
            }
            ForecastTrendChart(points: forecast.trend, color: tone)
        }
    }

    private var basisBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 12))
                Text("预测依据")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(AppColor.orangeLight)
            ForEach(forecast.basis, id: \.self) { line in
                HStack(alignment: .top, spacing: 6) {
                    Text("•")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(AppColor.orangeLight)
                    Text(line)
                        .font(.system(size: 12))
                        .lineSpacing(3)
                        .foregroundColor(AppColor.body)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var summaryBox: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "quote.opening")
                .font(.system(size: 12))
                .foregroundColor(tone)
            Text(forecast.summary)
                .font(.system(size: 12))
                .lineSpacing(3)
                .foregroundColor(AppColor.body)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(tone.opacity(0.10))
        .cornerRadius(10)
    }

    private var footerView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("预测数据更新：\(forecast.updatedAt) · 来源：\(forecast.source)")
                .font(.system(size: 10))
                .lineSpacing(2)
                .foregroundColor(AppColor.sub)
            Text("以上为第三方机构测算，预测仅供参考；最终调价结果以国家发展改革委当日公告为准。")
                .font(.system(size: 10))
                .lineSpacing(2)
                .foregroundColor(AppColor.sub)
        }
    }
}

private struct ForecastTrendChart: View {
    let points: [ForecastTrendPoint]
    let color: Color

    var body: some View {
        let maxAbs = max(points.map { abs($0.value) }.max() ?? 1.0, 1.0)
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(points) { point in
                VStack(spacing: 5) {
                    Text(String(format: "%+.0f", point.value))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(color)
                    RoundedRectangle(cornerRadius: 5)
                        .fill(LinearGradient(
                            gradient: Gradient(colors: [color.opacity(0.95), color.opacity(0.35)]),
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                        .frame(height: max(10, CGFloat(abs(point.value) / maxAbs) * 64))
                    Text(point.label)
                        .font(.system(size: 10))
                        .foregroundColor(AppColor.sub)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 4)
    }
}

private struct ForecastPendingCard: View {
    @State private var now = Date()
    private let countdownTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var schedule: (nextAdjust: String, remainDays: Int) {
        AdjustCalendar.current(from: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                Text("下一轮调价预测")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(AppColor.orangeLight)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(AppColor.orange.opacity(0.16))
            .cornerRadius(8)

            Text("下一调价窗口：\(schedule.nextAdjust)")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(AppColor.text)

            Text(AdjustCalendar.isWithin24Hours(from: now)
                 ? AdjustCalendar.remainCountdownText(from: now)
                 : (schedule.remainDays > 0 ? "距调价窗口还有 \(schedule.remainDays) 天" : "今晚 24:00 调价"))
                .font(.system(size: 13))
                .foregroundColor(AppColor.orangeLight)

            Text("新计价周期尚未开始（或上一窗口已落地），机构原油变化率与幅度测算将在周期启动后更新；请下拉刷新获取最新油价，最终结果以国家发改委公告为准。")
                .font(.system(size: 12))
                .lineSpacing(4)
                .foregroundColor(AppColor.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .darkCard()
        .onReceive(countdownTimer) { date in
            now = date
        }
    }
}

private struct ForecastHUDView: View {
    let message: HUDMessage

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: message.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 44, weight: .regular))
                .foregroundColor(AppColor.hudText)
            Text(message.text)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(AppColor.hudText)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 34)
        .background(AppColor.hudBg)
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(AppColor.hudStroke, lineWidth: 0.5)
        )
        .shadow(color: AppColor.hudShadow, radius: 18, y: 8)
        .padding(.horizontal, 30)
    }
}

private struct RoundCard: View {
    let round: AdjustmentRound
    private let names = ["92#", "95#", "98#", "0#"]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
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
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(AppColor.text)
                Spacer()
                Text(round.weekday)
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.sub)
            }

            if round.status == .flat {
                HStack(spacing: 6) {
                    Image(systemName: "pause.circle")
                        .font(.system(size: 12))
                    Text("汽、柴油价格不作调整（每吨调整金额不足 50 元）")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(AppColor.sub)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppColor.chip)
                .cornerRadius(9)
            } else {
                HStack(spacing: 8) {
                    tonChip(title: "汽油", value: round.gasPerTon)
                    tonChip(title: "柴油", value: round.dieselPerTon)
                }
            }

            if let changes = round.changes, changes.contains(where: { abs($0) > 0.0001 }) {
                retailChanges(changes)
            }

            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.system(size: 11))
                Text("生效时间: 调价日当天 24:00")
                    .font(.system(size: 12))
            }
            .foregroundColor(AppColor.sub)

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.orangeLight)
                Text(round.reason)
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundColor(AppColor.body)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .darkCard()
    }

    private func retailChanges(_ changes: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("本省折合升价变化")
                .font(.system(size: 10))
                .foregroundColor(AppColor.sub)
            HStack(spacing: 7) {
                ForEach(0..<4, id: \.self) { index in
                    let change = changes[index]
                    let positive = change >= 0
                    let arrow = positive ? "↑" : "↓"
                    Text("\(names[index]) \(arrow)\(abs(change).priceText)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(positive ? AppColor.up : AppColor.down)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background((positive ? AppColor.red : AppColor.green).opacity(0.12))
                        .cornerRadius(8)
                }
            }
        }
    }

    private func tonChip(title: String, value: Double) -> some View {
        let positive = value >= 0
        let color = positive ? AppColor.up : AppColor.down
        let sign = value > 0 ? "+" : ""
        return HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(AppColor.sub)
            Spacer(minLength: 0)
            Text("\(sign)\(Int(value.rounded())) 元/吨")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.12))
        .cornerRadius(9)
    }
}
