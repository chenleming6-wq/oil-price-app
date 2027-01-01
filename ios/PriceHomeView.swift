import SwiftUI

enum PriceTab {
    case detail
    case history
}

enum RefreshStatus: Equatable {
    case idle
    case loading
    case success
    case failure
}

/// 刷新结果 HUD（参考截图的黑色圆角提示：白色对勾圆 + 文字）
struct HUDMessage: Identifiable, Equatable {
    let id = UUID()
    let success: Bool
    let text: String
}

struct PriceHomeView: View {
    @State private var region = RegionCatalog.region(named: RegionDefaults.defaultName)
    @State private var tab: PriceTab = .detail
    @State private var showRegionSheet = false
    @State private var showForecast = false
    @State private var showVersion = false
    @State private var refreshStatus: RefreshStatus = .idle
    @State private var refreshTime = ""
    @State private var hud: HUDMessage?
    @State private var liveForecast: LiveForecast? = ForecastService.cached()
    @State private var forecastText: String = ForecastService.cached()?.homeSummaryText ?? "正在联网获取机构最新测算，请稍候…"
    @State private var priceSourceText = "数据来源：正在联网获取最新油价…"
    @State private var lastRefreshAt: Date = .distantPast
    @State private var refreshGeneration = 0

    /// 默认地区（手动选择后持久化）
    @AppStorage("defaultRegionName") private var defaultRegionName = "湖南"
    /// 是否手动设置过默认地区（手动默认优先于定位结果）
    @AppStorage("hasManualDefaultRegion") private var hasManualDefaultRegion = false
    /// 首次启动是否已经尝试过自动定位（只自动定位一次）
    @AppStorage("hasAttemptedInitialLocation") private var hasAttemptedInitialLocation = false

    @StateObject private var locator = HomeLocationService()
    @State private var locateHint = ""

    var body: some View {
        CompatNavigationStack {
            ZStack {
                AppColor.bg.ignoresSafeArea()

                GeometryReader { geo in
                    ScrollView {
                        VStack(spacing: 0) {
                            HeroCard(region: region, forecastText: forecastText,
                                     liveForecast: liveForecast,
                                     refreshStatus: refreshStatus, refreshTime: refreshTime,
                                     isLocating: locator.state == .locating,
                                     locateHint: locateHint,
                                     onRegion: { showRegionSheet = true },
                                     onLocate: { startLocate() },
                                     onNext: { showForecast = true })

                            HStack(spacing: 0) {
                                PriceTabButton(title: "油价详情", active: tab == .detail) { tab = .detail }
                                PriceTabButton(title: "历史走势", active: tab == .history) { tab = .history }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 16)
                            .overlay(
                                Rectangle()
                                    .frame(height: 1)
                                    .foregroundColor(AppColor.line),
                                alignment: .bottom
                            )

                            if tab == .detail {
                                DetailView(region: region, priceSourceText: priceSourceText)
                            } else {
                                HistoryView(region: region)
                            }
                        }
                        .padding(.bottom, 40)
                        // 内容不足一屏时也保持可滚动/可回弹，下拉刷新才能触发
                        .frame(minHeight: geo.size.height + 1, alignment: .top)
                    }
                    .compatRefreshable {
                        // 用非结构化任务执行刷新：下拉手势结束时系统可能取消刷新任务，
                        // 直接 await 会让 URLSession 抛出 cancelled，导致“全部数据源失败”
                        let work = Task { @MainActor in
                            await refresh(showHUD: true)
                        }
                        await work.value
                    }
                    .modifier(AlwaysBounceVertical())
                }

                if let hud {
                    RefreshHUDView(message: hud)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        .zIndex(10)
                }
            }
            .compatAnimation(.spring(response: 0.28, dampingFraction: 0.82), value: hud)
            .compatTask { await refresh() }
            .onAppear {
                // 首次启动自动定位一次；之后仅手动点击定位按钮触发
                if !hasAttemptedInitialLocation {
                    hasAttemptedInitialLocation = true
                    startLocate()
                }
            }
            // App 回到前台时若距上次刷新超过 60 秒，自动联网刷新现价与机构测算
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                guard Date().timeIntervalSince(lastRefreshAt) > 60 else { return }
                Task { await refresh() }
            }
            .navigationTitle(region.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    NavigationLink {
                        NationalSearchView()
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(AppColor.orange)
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .accessibilityLabel("搜索全国油价")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    ThemeToggleButton()
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showVersion = true
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundColor(AppColor.orange)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(AppColor.orange, lineWidth: 1.5))
                    }
                    .sheet(isPresented: $showVersion) {
                        CompatNavigationStack {
                            VersionLogView(showCloseButton: true)
                        }
                        .compatLargeSheet()
                    }
                }
            }
            .sheet(isPresented: $showRegionSheet) {
                RegionSheet(selected: region.name, defaultName: defaultRegionName) { name in
                    applyRegion(name: name, saveAsDefault: true, manual: true)
                    showRegionSheet = false
                }
                .compatLargeSheet()
            }
            .compatNavigationDestination(isActive: $showForecast) {
                ForecastView(region: region)
            }
        }
    }

    // MARK: - 地区切换与定位

    /// 应用地区：可选是否写入默认地址；manual 表示用户手动选择
    private func applyRegion(name: String, saveAsDefault: Bool, manual: Bool) {
        let picked = RegionCatalog.region(named: name)
        region = picked
        if saveAsDefault {
            defaultRegionName = picked.name
        }
        if manual {
            hasManualDefaultRegion = true
            locateHint = "已将\(picked.name)设为默认地址"
        }
        Task { await refresh() }
    }

    /// 手动点击定位按钮，或首次启动自动调用
    private func startLocate() {
        locateHint = "正在定位…"
        locator.request { province in
            handleLocateResult(province)
        }
    }

    /// 定位结果处理：成功切到所在省份；失败按优先级回退（手动默认 > 湖南省）
    private func handleLocateResult(_ province: String?) {
        if let province = province, RegionCatalog.contains(province) {
            let picked = RegionCatalog.region(named: province)
            let place = locator.locatedPlace
            applyRegion(name: picked.name, saveAsDefault: true, manual: false)
            locateHint = place.isEmpty ? "已定位到\(picked.name)" : "已定位到\(place)"
            return
        }

        if hasManualDefaultRegion {
            let fallback = RegionCatalog.region(named: defaultRegionName)
            if fallback.name != region.name {
                applyRegion(name: fallback.name, saveAsDefault: false, manual: false)
            }
            locateHint = "定位失败，使用默认地区\(fallback.name)"
        } else {
            let fallback = RegionCatalog.region(named: RegionCatalog.fallbackName)
            defaultRegionName = fallback.name
            if fallback.name != region.name {
                applyRegion(name: fallback.name, saveAsDefault: true, manual: false)
            }
            locateHint = "定位失败，已默认\(fallback.name)"
        }
    }

    @MainActor
    private func refresh(showHUD: Bool = false) async {
        let targetName = region.name
        refreshGeneration += 1
        let generation = refreshGeneration
        refreshStatus = .loading
        lastRefreshAt = Date()

        // 机构预测与现价并发联网，互不相等阻塞；预测结果一到立即展示
        let forecastTask = Task { await ForecastService.fetch(province: targetName) }

        do {
            // 多源自动换源：QQSUU / xxapi / 金投网 / 汽车之家，均带新鲜度校验与缓存兜底
            let quote = try await OilPriceService.fetchPrice(province: targetName)
            guard generation == refreshGeneration, region.name == targetName else { return }

            let keyToValue: [String: Double?] = [
                "92": quote.p92,
                "95": quote.p95,
                "98": quote.p98,
                "0": quote.p0
            ]

            let newPrices = region.prices.map { item -> FuelPrice in
                guard let value = keyToValue[item.key] ?? nil else { return item }
                return FuelPrice(key: item.key, name: item.name, price: value)
            }
            var newHistory = region.history
            if !newHistory.isEmpty {
                var last = newHistory[newHistory.count - 1]
                for (key, idx) in [("92", 0), ("95", 1), ("98", 2), ("0", 3)] {
                    if let value = keyToValue[key] ?? nil { last[idx] = value }
                }
                newHistory[newHistory.count - 1] = last
            }

            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            refreshTime = formatter.string(from: Date())
            let schedule = AdjustCalendar.current()
            var newLastChanges = [region.lastChange("92"), region.lastChange("95"), region.lastChange("98"), region.lastChange("0")]
            if let mem = ChangeMemory.values(for: targetName), mem.count == 4 {
                newLastChanges = mem
            }
            for (index, value) in [quote.change92, quote.change95, quote.change98, quote.change0].enumerated() {
                if let value = value { newLastChanges[index] = value }
            }
            let isCachedQuote = quote.source.contains("缓存")
            let dateLabel = quote.date ?? (quote.time.map { String($0.prefix(10)) } ?? "")
            region = RegionPrices(
                name: region.name,
                prices: newPrices,
                updateDate: isCachedQuote ? "缓存 \(dateLabel)" : "实时获取 " + refreshTime,
                nextAdjust: schedule.nextAdjust,
                remainDays: schedule.remainDays,
                history: newHistory,
                lastChanges: newLastChanges
            )
            refreshStatus = .success

            if let time = quote.time, !time.isEmpty {
                priceSourceText = "· 现价来源：\(quote.source)（数据时间 \(time)），以加油站公示为准"
            } else if let date = quote.date, !date.isEmpty {
                priceSourceText = "· 现价来源：\(quote.source)（数据日期 \(date)），以加油站公示为准"
            } else {
                priceSourceText = "· 现价来源：\(quote.source)，以加油站公示为准"
            }
        } catch {
            guard generation == refreshGeneration, region.name == targetName else { return }
            refreshStatus = .failure
            let reason = OilPriceService.describe(error)
            priceSourceText = "· 现价更新失败（\(reason)），展示最近一次数据"
        }

        let forecastResult = await forecastTask.value
        guard generation == refreshGeneration, region.name == targetName else { return }
        if let f = forecastResult {
            liveForecast = f
            forecastText = f.homeSummaryText
            if showHUD { presentHUD(success: true) }
        } else {
            liveForecast = nil
            forecastText = "暂未获取到本轮机构测算，请下拉刷新重试；最终调价以国家发改委公告为准。"
            if showHUD { presentHUD(success: refreshStatus == .success) }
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

    /// 把网络错误转成可读的中文原因
    private static func describe(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut: return "连接超时"
            case .notConnectedToInternet: return "无网络连接"
            case .cannotFindHost, .cannotConnectToHost: return "无法连接服务器"
            case .networkConnectionLost: return "网络连接中断"
            case .secureConnectionFailed: return "安全连接失败"
            default: return urlError.localizedDescription
            }
        }
        let ns = error as NSError
        if ns.domain == "OilPriceService" {
            return ns.localizedDescription
        }
        return ns.localizedDescription
    }

    private static func parsePrice(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned)
    }
}

/// 内容不足一屏时也允许回弹，保证 `.refreshable` 下拉手势可触发（iOS 16.4+）
private struct AlwaysBounceVertical: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.scrollBounceBehavior(.always, axes: .vertical)
        } else {
            content
        }
    }
}

/// 黑色圆角 HUD：白色圆形对勾/叉 + 提示文字（参考设计稿）
private struct RefreshHUDView: View {
    let message: HUDMessage

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: message.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 48, weight: .regular))
                .foregroundColor(AppColor.hudText)
            Text(message.text)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(AppColor.hudText)
        }
        .padding(.vertical, 26)
        .padding(.horizontal, 46)
        .background(AppColor.hudBg)
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(AppColor.hudStroke, lineWidth: 0.5)
        )
        .shadow(color: AppColor.hudShadow, radius: 18, y: 8)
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
                    .foregroundColor(active ? AppColor.orangeLight : AppColor.sub)
                    .padding(.bottom, 10)
                Rectangle()
                    .frame(height: active ? 2 : 0)
                    .foregroundColor(AppColor.orangeLight)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct HeroCard: View {
    let region: RegionPrices
    let forecastText: String
    let liveForecast: LiveForecast?
    let refreshStatus: RefreshStatus
    let refreshTime: String
    let isLocating: Bool
    let locateHint: String
    let onRegion: () -> Void
    let onLocate: () -> Void
    let onNext: () -> Void

    /// 倒计时当前时间基准：定时刷新，保证不足 24 小时时剩余小时/分钟持续准确
    @State private var now = Date()
    private let countdownTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    /// 每次渲染按当前时间实时取值：刷新/切换地区/跨天/倒计时跳动都会更新
    private var schedule: (nextAdjust: String, remainDays: Int) {
        AdjustCalendar.current(from: now)
    }

    /// 92 号汽油相对上次实际调价的涨跌文案，如「相对上次调整: -0.35 元」「相对上次调整: +0.35 元」
    private var lastAdjustLabel: String {
        let delta = region.lastChange("92")
        if abs(delta) < 0.005 {
            return "相对上次调整: 0.00 元"
        }
        let sign = delta > 0 ? "+" : "-"
        return "相对上次调整: \(sign)\(String(format: "%.2f", abs(delta))) 元"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Button(action: onRegion) {
                            HStack(spacing: 5) {
                                Image(systemName: "location.fill")
                                    .font(.system(size: 12))
                                Text(region.name)
                                    .font(.system(size: 13, weight: .semibold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .opacity(0.85)
                            }
                            .foregroundColor(AppColor.onHero)
                        }
                        .buttonStyle(.plain)

                        // 手动定位按钮：首次启动自动定位后，后续仅点击这里触发
                        Button(action: onLocate) {
                            Group {
                                if isLocating {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: AppColor.onHero))
                                        .scaleEffect(0.55)
                                } else {
                                    Image(systemName: "location.circle")
                                        .font(.system(size: 15, weight: .semibold))
                                }
                            }
                            .foregroundColor(AppColor.onHero)
                            .frame(width: 26, height: 26)
                            .background(AppColor.onHero.opacity(0.14))
                            .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLocating)
                        .accessibilityLabel("自动定位当前位置")
                    }

                    if !locateHint.isEmpty {
                        Text(locateHint)
                            .font(.system(size: 10))
                            .foregroundColor(AppColor.onHero.opacity(0.8))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    if refreshStatus == .loading {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: AppColor.onHero))
                            .scaleEffect(0.6)
                        Text("刷新中…")
                    } else if refreshStatus == .success {
                        Image(systemName: "checkmark.circle.fill")
                        Text("刷新成功 \(refreshTime)")
                    } else if refreshStatus == .failure {
                        Image(systemName: "exclamationmark.circle.fill")
                        Text("刷新失败")
                    } else {
                        Text("生效于: \(region.updateDate)")
                    }
                }
                .font(.system(size: 11))
                .foregroundColor(AppColor.onHero.opacity(0.85))
            }

            VStack(spacing: 2) {
                Text("92号汽油")
                    .font(.system(size: 13))
                    .foregroundColor(AppColor.onHero.opacity(0.82))
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("¥").font(.system(size: 24, weight: .semibold)).lineLimit(1)
                    Text(region.price("92").priceText)
                        .font(.system(size: 46, weight: .bold))
                        .lineLimit(1)
                    Text("元/升")
                        .font(.system(size: 13))
                        .foregroundColor(AppColor.onHero.opacity(0.82))
                        .lineLimit(1)
                    Text(lastAdjustLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(AppColor.onHero.opacity(0.88))
                        .padding(.leading, 8)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundColor(AppColor.onHero)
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
                .foregroundColor(AppColor.onHero.opacity(0.22))
                .padding(.top, 16)

            Button(action: onNext) {
                // 整个下半区域（下次调价行 + 说明/数据来源文字）都可点击，统一进入调价预测页
                VStack(alignment: .leading, spacing: 0) {
                    if AdjustCalendar.isWithin24Hours(from: now) {
                        HStack(spacing: 5) {
                            Image(systemName: "calendar")
                                .font(.system(size: 12))
                            Text("下次调价: ")
                            Text(schedule.nextAdjust).fontWeight(.semibold)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12))
                        }
                        .font(.system(size: 12))
                        .foregroundColor(AppColor.onHero)
                        .padding(.top, 12)

                        Text(AdjustCalendar.remainCountdownText(from: now))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(AppColor.onHero)
                            .padding(.top, 4)
                    } else {
                        HStack(spacing: 5) {
                            Image(systemName: "calendar")
                                .font(.system(size: 12))
                            Text("下次调价: ")
                            Text(schedule.nextAdjust).fontWeight(.semibold)
                            Text(schedule.remainDays > 0 ? "· 剩余 \(schedule.remainDays) 天" : "· 今晚 24:00 调价")
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12))
                        }
                        .font(.system(size: 12))
                        .foregroundColor(AppColor.onHero)
                        .padding(.top, 12)
                    }

                    Text(forecastText)
                        .font(.system(size: 11))
                        .lineSpacing(4)
                        .foregroundColor(AppColor.onHero.opacity(0.92))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 7)

                    if let forecast = liveForecast {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                ForEach(forecast.fuelEstimates) { item in
                                    Text("\(item.name) \(item.signedText)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(AppColor.onHero)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 4)
                                        .background(Color.white.opacity(0.2))
                                        .cornerRadius(7)
                                }
                            }
                            Text(forecast.belowThreshold ? "预计每升参考（搁浅则均为 0 元/升）· 单位：元/升" : "机构测算折合每升参考 · 单位：元/升")
                                .font(.system(size: 9))
                                .foregroundColor(AppColor.onHero.opacity(0.78))
                        }
                        .padding(.top, 6)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [AppColor.heroStart, AppColor.heroEnd],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .cornerRadius(22)
        .shadow(color: AppColor.heroShadow, radius: 14, y: 6)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .onReceive(countdownTimer) { date in
            now = date
        }
    }
}

private struct MiniPrice: View {
    let title: String
    let value: Double

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(AppColor.onHero.opacity(0.8))
            Text("¥\(value.priceText)")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(AppColor.onHero)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.22))
        .cornerRadius(14)
    }
}

private struct DetailView: View {
    let region: RegionPrices
    let priceSourceText: String

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                ForEach(region.prices) { item in
                    HStack {
                        Image(systemName: "drop.fill")
                            .foregroundColor(AppColor.orangeLight)
                        Text(item.name)
                            .font(.system(size: 15))
                        Spacer()
                        Text("¥\(item.price.priceText)")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(AppColor.orangeLight)
                        Text("元/升")
                            .font(.system(size: 11))
                            .foregroundColor(AppColor.sub)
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
                        .foregroundColor(AppColor.orangeLight)
                    Text("说明").font(.system(size: 14, weight: .semibold))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("· 本轮价格生效时间：\(AdjustCalendar.lastPassedWindowText())")
                    Text(priceSourceText)
                    Text("· 备用源自动切换：QQSUU / xxapi / 金投网 / 汽车之家（均校验本轮新鲜度）")
                    Text("· 实际价格以加油站公示价格为准")
                    Text("· 油价调整周期为 10 个工作日")
                }
                .font(.system(size: 12))
                .lineSpacing(4)
                .foregroundColor(AppColor.sub)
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
    let defaultName: String
    let onSelect: (String) -> Void

    @State private var query = ""

    private var rows: [NationalPrice] {
        let base = ProvinceDirectory.sorted(NationalSnapshot.rows)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter { ProvinceDirectory.matches($0, query: q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("选择地区")
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 14)
                .padding(.bottom, 10)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundColor(AppColor.sub)
                TextField("搜索省份 / 城市，如 湖南、北京、广州", text: $query)
                    .font(.system(size: 14))
                    .foregroundColor(AppColor.text)
                    .compatSearchField()
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(AppColor.sub)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(AppColor.field)
            .cornerRadius(12)
            .padding(.horizontal, 16)

            Text("点击地区即可设为默认地址 · 当前默认：\(defaultName)")
                .font(.system(size: 11))
                .foregroundColor(AppColor.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 4)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        Button {
                            onSelect(row.region)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(row.region)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundColor(AppColor.text)
                                        if row.region == defaultName {
                                            Text("默认")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundColor(AppColor.orangeLight)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(AppColor.orange.opacity(0.18))
                                                .cornerRadius(5)
                                        }
                                    }
                                    Text("\(row.fullName) · 92号 ¥\(row.priceText("92"))")
                                        .font(.system(size: 11))
                                        .foregroundColor(AppColor.sub)
                                }
                                Spacer()
                                if row.region == selected {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(AppColor.orange)
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().background(AppColor.line).padding(.leading, 20)
                    }

                    if rows.isEmpty {
                        VStack(spacing: 6) {
                            Text("没有找到「\(query)」相关的地区")
                                .font(.system(size: 14, weight: .semibold))
                            Text("试试输入省份或城市名，例如 湖南、北京、广州")
                                .font(.system(size: 12))
                                .foregroundColor(AppColor.sub)
                        }
                        .padding(.vertical, 28)
                    }
                }
            }
            .compatScrollDismissKeyboard()
        }
        .background(AppColor.card.ignoresSafeArea())
    }
}
