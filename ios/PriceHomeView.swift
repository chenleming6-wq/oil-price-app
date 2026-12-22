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
    @State private var region = SampleData.regions[0]
    @State private var tab: PriceTab = .detail
    @State private var showRegionSheet = false
    @State private var showForecast = false
    @State private var showVersion = false
    @State private var refreshStatus: RefreshStatus = .idle
    @State private var refreshTime = ""
    @State private var hud: HUDMessage?
    @State private var isRefreshing = false
    @State private var forecastText = "2026年12月10日国内成品油价格不作调整，未调金额纳入下次调价时累加或冲抵。下一个调价窗口为 12月24日 24:00，实际结果以国家发改委公告为准。"

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                GeometryReader { geo in
                    ScrollView {
                        VStack(spacing: 0) {
                            HeroCard(region: region, forecastText: forecastText,
                                     refreshStatus: refreshStatus, refreshTime: refreshTime) {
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
                        // 内容不足一屏时也保持可滚动/可回弹，下拉刷新才能触发
                        .frame(minHeight: geo.size.height + 1, alignment: .top)
                    }
                    .refreshable {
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
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: hud)
            .task { await refresh() }
            .navigationTitle(region.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    NavigationLink {
                        NationalSearchView()
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(AppColor.orange)
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .accessibilityLabel("搜索全国油价")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await refresh(showHUD: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(AppColor.orange)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showVersion = true
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(AppColor.orange)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(AppColor.orange, lineWidth: 1.5))
                    }
                }
            }
            .alert("油价查询 · 版本 1.0", isPresented: $showVersion) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("由陈乐明设计开发，仅供自用")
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
    private func refresh(showHUD: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        refreshStatus = .loading
        do {
            // 自动换源：QQSUU 主源失败时依次尝试 xxapi / 金投网备用源
            let quote = try await OilPriceService.fetchPrice(province: region.name)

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
            region = RegionPrices(
                name: region.name,
                prices: newPrices,
                updateDate: "实时获取 " + refreshTime,
                nextAdjust: region.nextAdjust,
                remainDays: region.remainDays,
                history: newHistory
            )
            refreshStatus = .success

            if let time = quote.time, !time.isEmpty {
                forecastText = "数据时间：\(time)。价格来源：\(quote.source)，实际价格以加油站公示为准。"
            } else if let date = quote.date, !date.isEmpty {
                forecastText = "数据日期：\(date)。价格来源：\(quote.source)，实际价格以加油站公示为准。"
            }
            if showHUD { presentHUD(success: true) }
        } catch {
            refreshStatus = .failure
            // 显示具体失败原因，便于定位（超时/无网络/服务器错误等）
            let reason = OilPriceService.describe(error)
            forecastText = "获取最新数据失败（\(reason)），已显示最近一次数据。"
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
                .foregroundStyle(.white)
            Text(message.text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
        }
        .padding(.vertical, 26)
        .padding(.horizontal, 46)
        .background(Color.black.opacity(0.86))
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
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
    let refreshStatus: RefreshStatus
    let refreshTime: String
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

                HStack(spacing: 5) {
                    if refreshStatus == .loading {
                        ProgressView()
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
                // 整个下半区域（下次调价行 + 说明/数据来源文字）都可点击，统一进入调价预测页
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar")
                            .font(.system(size: 12))
                        Text("下次调价: ")
                        Text(region.nextAdjust).fontWeight(.semibold)
                        Text("· 剩余 \(region.remainDays) 天")
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .padding(.top, 12)

                    Text(forecastText)
                        .font(.system(size: 11))
                        .lineSpacing(4)
                        .foregroundStyle(.white.opacity(0.92))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 7)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
