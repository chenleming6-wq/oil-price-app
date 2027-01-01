import SwiftUI

struct ForecastView: View {
    @State private var liveRegion: RegionPrices
    @State private var rounds: [AdjustmentRound]
    @State private var liveForecast: LiveForecast? = ForecastService.cached()
    @State private var onlineOfficial: [OnlineOfficialRound] = OfficialHistoryService.cached()
    @State private var hasCompletedInitialLoad = false
    @State private var filter = "全部"
    @State private var bellOn = false
    @State private var isRefreshing = false
    @State private var hud: HUDMessage?
    @State private var pullHold = PullHoldProgress(isHolding: false, remaining: 3.0)
    @State private var lastRefreshAt: Date = .distantPast
    private let cacheExpiryTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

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
            if pullHold.isHolding {
                VStack {
                    VStack(spacing: 7) {
                        Text(String(format: "继续按住 %.1f 秒获取最新", pullHold.remaining))
                            .font(.system(size: 13, weight: .semibold))
                        ProgressView(value: max(0, 3.0 - pullHold.remaining), total: 3.0)
                            .progressViewStyle(LinearProgressViewStyle(tint: AppColor.orange))
                            .frame(width: 170)
                    }
                    .foregroundColor(AppColor.text)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 20)
                    .darkCard()
                    Spacer(minLength: 0)
                }
                .padding(.top, 6)
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(12)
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
        .compatTask {
            // 进入预测页自动联网获取最新机构测算、现价与官方新轮次，无需手动下拉
            await refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            guard !isRefreshing else { return }
            Task { await refresh() }
        }
        .onReceive(cacheExpiryTimer) { _ in
            guard !isRefreshing else { return }
            guard RefreshCacheStore.isExpired(for: liveRegion.name) else { return }
            guard Date().timeIntervalSince(lastRefreshAt) >= 60 else { return }
            Task { await refresh() }
        }
    }

    private var content: some View {
        LazyVStack(spacing: 12) {
            LiveForecastCard(
                forecast: liveForecast,
                region: liveRegion,
                isLoading: isRefreshing,
                hasLoaded: hasCompletedInitialLoad
            )
            .background(
                PullHoldRefreshProbe(
                    onProgress: { p in pullHold = p },
                    onTrigger: {
                        Task { await refresh(showHUD: true, forceNetwork: true) }
                    }
                )
            )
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
                Text("共 \(rounds.count) 轮")
                    .font(.system(size: 11))
                    .foregroundColor(AppColor.sub)
            }
            Text("\(counts.up)涨 \(counts.down)跌 \(counts.flat)搁浅 · 来源：国家发改委公告（标准品每吨调整额）")
                .font(.system(size: 11))
                .foregroundColor(AppColor.orangeLight)
            Text("调价周期 10 个工作日，生效时间为调价日当天 24:00；缓存 8 小时内直接读取不联网，下拉按住 3 秒强制获取最新。")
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
    private func refresh(showHUD: Bool = false, forceNetwork: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            hasCompletedInitialLoad = true
        }
        let province = liveRegion.name
        lastRefreshAt = Date()

        if !forceNetwork, let cached = RefreshCacheStore.fresh(for: province) {
            liveRegion = RefreshCacheStore.mergedRegion(
                from: liveRegion, quote: cached.quote,
                updateDate: "缓存 " + RefreshCacheStore.clockText(cached.savedAt)
            )
            if let f = cached.forecast { liveForecast = f }
            rounds = OfficialHistoryService.mergedRounds(for: liveRegion, online: OfficialHistoryService.cached())
            if showHUD { presentHUD(success: true, customText: "已读8h内缓存") }
            return
        }

        // 预测、现价、官方历史轮次三路并发联网
        async let forecastResult = ForecastService.fetch(province: province)
        async let officialResult = OfficialHistoryService.fetch()

        var priceOK = false
        var fetchedQuote: OilPriceQuote? = nil
        do {
            let quote = try await OilPriceService.fetchPrice(province: province)
            fetchedQuote = quote
            let keyToValue: [String: Double?] = [
                "92": quote.p92, "95": quote.p95, "98": quote.p98, "0": quote.p0
            ]
            if keyToValue.values.contains(where: { $0 != nil }) {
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
                var changes = [liveRegion.lastChange("92"), liveRegion.lastChange("95"), liveRegion.lastChange("98"), liveRegion.lastChange("0")]
                if let mem = ChangeMemory.values(for: province), mem.count == 4 { changes = mem }
                for (index, value) in [quote.change92, quote.change95, quote.change98, quote.change0].enumerated() {
                    if let value = value { changes[index] = value }
                }
                let updated = RegionPrices(
                    name: liveRegion.name,
                    prices: newPrices,
                    updateDate: "实时获取 " + formatter.string(from: Date()),
                    nextAdjust: schedule.nextAdjust,
                    remainDays: schedule.remainDays,
                    history: newHistory,
                    lastChanges: changes
                )
                liveRegion = updated
                priceOK = !quote.source.contains("缓存")
            }
        } catch {
            priceOK = false
        }

        let fetchedForecast = await forecastResult
        let fetchedOfficial = await officialResult
        liveForecast = fetchedForecast
        onlineOfficial = fetchedOfficial
        rounds = OfficialHistoryService.mergedRounds(for: liveRegion, online: fetchedOfficial)
        if let q = fetchedQuote {
            RefreshCacheStore.save(quote: q, forecast: fetchedForecast, for: province)
        }
        if showHUD {
            presentHUD(success: priceOK || fetchedForecast != nil,
                       customText: priceOK || fetchedForecast != nil ? "最新数据已更新" : nil)
        }
    }

    @MainActor
    private func presentHUD(success: Bool, customText: String? = nil) {
        let msg = HUDMessage(success: success, text: customText ?? (success ? "刷新成功" : "刷新失败"))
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

/// 实时多源机构测算主卡片：所有数值均来自联网抓取或最近一次联网缓存
private struct LiveForecastCard: View {
    let forecast: LiveForecast?
    let region: RegionPrices
    let isLoading: Bool
    let hasLoaded: Bool

    @State private var now = Date()
    private let countdownTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var schedule: (nextAdjust: String, remainDays: Int) {
        AdjustCalendar.current(from: now)
    }

    var body: some View {
        Group {
            if let forecast {
                contentCard(forecast)
            } else {
                loadingOrEmptyCard
            }
        }
        .onReceive(countdownTimer) { date in
            now = date
        }
    }

    private func contentCard(_ item: LiveForecast) -> some View {
        let tone: Color = item.direction == "上调" ? AppColor.up : (item.direction == "下调" ? AppColor.down : AppColor.sub)
        let arrow = item.direction == "上调" ? "↑" : (item.direction == "下调" ? "↓" : "●")
        return VStack(alignment: .leading, spacing: 14) {
            // 顶部标签与倒计时
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                    Text("下一轮 · 实时测算")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(AppColor.orangeLight)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(AppColor.orange.opacity(0.16))
                .cornerRadius(8)

                if item.fromCache {
                    Text("缓存")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(AppColor.sub)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(AppColor.chip)
                        .cornerRadius(6)
                }

                Spacer(minLength: 4)

                if isLoading {
                    ProgressView()
                        .scaleEffect(0.75)
                        .frame(width: 18, height: 18)
                }
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                        .font(.system(size: 11))
                    Text(AdjustCalendar.remainBadgeText(from: now))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(AppColor.orangeLight)
            }

            // 窗口与方向
            VStack(alignment: .leading, spacing: 6) {
                Text("下一轮调价窗口 · \(schedule.nextAdjust)")
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.sub)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(arrow)
                        .font(.system(size: 25, weight: .heavy))
                        .foregroundColor(tone)
                    Text(item.directionTitle)
                        .font(.system(size: item.belowThreshold && item.direction != "搁浅" ? 22 : 26, weight: .bold))
                        .foregroundColor(AppColor.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                if AdjustCalendar.isWithin24Hours(from: now) {
                    Text(AdjustCalendar.remainCountdownText(from: now))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AppColor.orangeLight)
                } else {
                    Text(schedule.remainDays > 0 ? "距调价窗口还有 \(schedule.remainDays) 天" : "今晚 24:00 调价")
                        .font(.system(size: 12))
                        .foregroundColor(AppColor.orangeLight)
                }
            }

            // 50 元/吨搁浅线提示
            if item.belowThreshold {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13))
                    Text("当前测算幅度不足每吨 50 元。按现行机制，若到窗口日调幅仍不足 50 元，汽、柴油价格不作调整（搁浅），未调金额纳入下次累加或冲抵。")
                        .font(.system(size: 12))
                        .lineSpacing(3)
                    Spacer(minLength: 0)
                }
                .foregroundColor(AppColor.orangeLight)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppColor.orange.opacity(0.12))
                .cornerRadius(10)
            }

            // 吨价与升价区间
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("预计吨价调整（参考）")
                        .font(.system(size: 11))
                        .foregroundColor(AppColor.sub)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(tonValueText(item.signedTon))
                            .font(.system(size: 23, weight: .bold))
                            .foregroundColor(tone)
                        Text("元/吨")
                            .font(.system(size: 11))
                            .foregroundColor(AppColor.sub)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(AppColor.chip)
                .cornerRadius(12)

                VStack(alignment: .leading, spacing: 5) {
                    Text("折合升价（参考）")
                        .font(.system(size: 11))
                        .foregroundColor(AppColor.sub)
                    Text(item.literRangeText)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(tone)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(AppColor.chip)
                .cornerRadius(12)
            }

            // 变化率、工作日进度、来源日期
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    metricCell(title: "原油变化率", value: item.changeRate.map { String(format: "%+.2f%%", $0) } ?? "—", color: tone)
                    metricCell(title: "计价工作日", value: item.workDays.map { "\($0)/\(item.totalWorkDays) 天" } ?? "—", color: AppColor.text)
                    metricCell(title: "数据日期", value: shortDate(item.sourceDate), color: AppColor.text)
                }
                if let days = item.workDays {
                    ProgressView(value: Double(min(max(days, 0), item.totalWorkDays)), total: Double(max(item.totalWorkDays, 1)))
                        .progressViewStyle(LinearProgressViewStyle(tint: tone))
                }
            }
            .padding(.top, 2)

            Divider().background(AppColor.line)

            // 四个标号预计每升涨跌
            VStack(alignment: .leading, spacing: 8) {
                Text("折合每升预计（参考）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(AppColor.text)
                HStack(spacing: 6) {
                    ForEach(item.fuelEstimates) { fuel in
                        Text("\(fuel.name) \(fuel.signedText)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(fuel.value > 0.004 ? AppColor.up : (fuel.value < -0.004 ? AppColor.down : AppColor.sub))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background((fuel.value > 0.004 ? AppColor.red : (fuel.value < -0.004 ? AppColor.green : AppColor.sub)).opacity(0.12))
                            .cornerRadius(8)
                    }
                }
            }

            // 本省调价后预计价
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(region.name) · 调价后预计价")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(AppColor.text)
                    Spacer()
                    Text("现价 + 预计升价测算")
                        .font(.system(size: 10))
                        .foregroundColor(AppColor.sub)
                }
                HStack(spacing: 0) {
                    ForEach(item.fuelEstimates) { fuel in
                        predictedPriceColumn(fuel: fuel, tone: tone)
                    }
                }
            }
            .padding(12)
            .background(AppColor.chip)
            .cornerRadius(12)

            // 说明原文与多来源对比合为一组（控制外层 VStack 子视图数量不超过 10）
            VStack(alignment: .leading, spacing: 10) {
                // 机构测算说明原文
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "quote.opening")
                            .font(.system(size: 11))
                        Text("机构测算说明")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(AppColor.orangeLight)
                    Text(item.summary)
                        .font(.system(size: 12))
                        .lineSpacing(4)
                        .foregroundColor(AppColor.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tone.opacity(0.08))
                .cornerRadius(10)

                // 多机构测算口径对比
                if !item.alternatives.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("多来源测算交叉对比")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(AppColor.text)
                            Spacer()
                            Text("口径不同供参考")
                                .font(.system(size: 10))
                                .foregroundColor(AppColor.sub)
                        }
                        ForEach(item.alternatives) { brief in
                            VStack(spacing: 0) {
                                HStack(alignment: .center, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(brief.sourceName)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundColor(AppColor.text)
                                        Text(brief.sourceDate)
                                            .font(.system(size: 10))
                                            .foregroundColor(AppColor.sub)
                                    }
                                    Spacer(minLength: 4)
                                    Text(brief.summaryText)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(brief.direction == "下调" ? AppColor.down : (brief.direction == "搁浅" ? AppColor.sub : AppColor.up))
                                        .multilineTextAlignment(.trailing)
                                }
                                .padding(.vertical, 4)
                                if brief.id != item.alternatives.last?.id {
                                    Divider().background(AppColor.line)
                                }
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("来源：\(item.sourceName) · 抓取于 \(item.fetchedClockText)" + (item.fromCache ? "（本地缓存）" : "（实时网络）"))
                    .font(.system(size: 10))
                    .foregroundColor(AppColor.sub)
                Text("以上为第三方公开机构测算汇总，仅供参考；最终调价结果以国家发展改革委公告为准。")
                    .font(.system(size: 10))
                    .lineSpacing(2)
                    .foregroundColor(AppColor.sub)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .darkCard()
    }

    private var loadingOrEmptyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                Text("下一轮调价预测 · 实时联网获取")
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

            if isLoading || !hasLoaded {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在并发抓取多个公开数据源的最新测算…")
                        .font(.system(size: 12))
                        .foregroundColor(AppColor.sub)
                }
            } else {
                Text("暂未获取到当前窗口的机构测算数据，下拉并按住 3 秒强制重试；App 会自动切换多个预测源。")
                    .font(.system(size: 12))
                    .lineSpacing(4)
                    .foregroundColor(AppColor.sub)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .darkCard()
    }

    private func predictedPriceColumn(fuel: ForecastFuelEstimate, tone: Color) -> some View {
        let current = region.price(fuel.key)
        return VStack(spacing: 3) {
            Text(fuel.name)
                .font(.system(size: 10))
                .foregroundColor(AppColor.sub)
            Text(current > 0 ? "¥\((current + fuel.value).priceText)" : "—")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(tone)
            Text(current > 0 ? "现价 ¥\(current.priceText)" : "暂无现价")
                .font(.system(size: 9))
                .foregroundColor(AppColor.sub)
        }
        .frame(maxWidth: .infinity)
    }

    private func tonValueText(_ signed: Double?) -> String {
        guard let v = signed else { return "待定" }
        if abs(v) < 0.5 { return "0" }
        return String(format: "%+.0f", v)
    }

    private func metricCell(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(AppColor.sub)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shortDate(_ raw: String) -> String {
        let parts = raw.prefix(10).split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) else { return raw.isEmpty ? "—" : raw }
        return "\(m)月\(d)日"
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
