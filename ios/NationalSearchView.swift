import SwiftUI

enum NationFilter: String, CaseIterable {
    case all = "全部"
    case up = "上涨"
    case down = "下跌"
    case flat = "持平"
}

/// 全国油价搜索：支持省份、全称、城市别名搜索，数据来自多接口自动切换，全部失败时显示内置快照
struct NationalSearchView: View {
    @State private var board: NationalPriceBoard?
    @State private var query = ""
    @State private var filter: NationFilter = .all
    @State private var loading = true
    @State private var hud: HUDMessage?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 12) {
                    searchBar
                    filterBar

                    if loading && board == nil {
                        loadingCard
                    } else if let board {
                        summary(board)
                        if board.offline {
                            offlineBanner(board)
                        }
                        if filtered.isEmpty {
                            emptyCard
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(filtered) { item in
                                    NationalPriceCard(item: item)
                                }
                            }
                        }
                        footer(board)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .compatScrollDismissKeyboard()
            .modifier(SearchAlwaysBounce())

            if let hud {
                SearchHUDView(message: hud)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .compatAnimation(.spring(response: 0.28, dampingFraction: 0.82), value: hud)
        .navigationTitle("全国油价")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await load(showHUD: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundColor(AppColor.orange)
                }
                .accessibilityLabel("刷新全国油价")
            }
        }
        .compatRefreshable {
            let work = Task { @MainActor in
                await load(showHUD: true)
            }
            await work.value
        }
        .compatTask {
            if board == nil { await load() }
        }
    }

    // MARK: - 数据

    private var filtered: [NationalPrice] {
        guard let board else { return [] }
        return board.prices.filter { item in
            guard ProvinceDirectory.matches(item, query: query) else { return false }
            switch filter {
            case .all: return true
            case .up: return item.change92 > 0.0001
            case .down: return item.change92 < -0.0001
            case .flat: return abs(item.change92) <= 0.0001
            }
        }
    }

    @MainActor
    private func load(showHUD: Bool = false) async {
        if board == nil { loading = true }
        let result = await OilPriceService.fetchNationalBoard()
        board = result
        loading = false
        if showHUD {
            presentHUD(
                success: !result.offline,
                text: result.offline ? "刷新失败，显示离线数据" : "刷新成功"
            )
        }
    }

    @MainActor
    private func presentHUD(success: Bool, text: String) {
        let msg = HUDMessage(success: success, text: text)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { hud = msg }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if hud?.id == msg.id {
                withAnimation(.easeOut(duration: 0.2)) { hud = nil }
            }
        }
    }

    // MARK: - 搜索区

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(AppColor.sub)
            TextField("搜索省份 / 城市，如 湖南、北京、广州", text: $query)
                .font(.system(size: 15))
                .foregroundColor(.white)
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
        .padding(.vertical, 11)
        .background(AppColor.card)
        .cornerRadius(14)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ForEach(NationFilter.allCases, id: \.self) { item in
                Button {
                    filter = item
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 12, weight: filter == item ? .semibold : .regular))
                        .foregroundColor(filter == item ? .white : AppColor.sub)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(filter == item ? AppColor.orange : AppColor.card)
                        .cornerRadius(10)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private func summary(_ board: NationalPriceBoard) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("全国 \(board.prices.count) 个省级地区油价")
                    .font(.system(size: 15, weight: .semibold))
                Text("数据日期 \(board.updatedAt) · 来源 \(board.sourceName)")
                    .font(.system(size: 11))
                    .foregroundColor(AppColor.sub)
            }
            Spacer()
            if board.offline {
                Text("离线快照")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(AppColor.orangeLight)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppColor.orange.opacity(0.16))
                    .cornerRadius(8)
            } else if !board.failures.isEmpty {
                Text("已切换备用源")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(AppColor.orangeLight)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppColor.orange.opacity(0.16))
                    .cornerRadius(8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private func offlineBanner(_ board: NationalPriceBoard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundColor(AppColor.orangeLight)
                Text("在线接口暂时不可用，当前显示内置离线快照")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
            }
            if !board.failures.isEmpty {
                Text(board.failures.joined(separator: "；"))
                    .font(.system(size: 10))
                    .foregroundColor(AppColor.sub)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppColor.card)
        .cornerRadius(14)
    }

    private var loadingCard: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("正在获取全国油价…")
                .font(.system(size: 12))
                .foregroundColor(AppColor.sub)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .background(AppColor.card)
        .cornerRadius(18)
    }

    private var emptyCard: some View {
        VStack(spacing: 6) {
            Text("没有找到「\(query)」相关的地区")
                .font(.system(size: 14, weight: .semibold))
            Text("试试输入省份或城市名，例如 湖南、北京、广州")
                .font(.system(size: 12))
                .foregroundColor(AppColor.sub)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 16)
        .background(AppColor.card)
        .cornerRadius(18)
    }

    private func footer(_ board: NationalPriceBoard) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("· 价格单位：元/升，为各省最高零售价，实际以加油站公示为准")
            Text("· 数据源按顺序自动切换：xxapi 全国接口 → 金投网数据中心 → 内置快照")
            Text("· 涨跌额取最近一次实际调价（非搁浅）的变化，仅供参考")
        }
        .font(.system(size: 11))
        .foregroundColor(AppColor.sub)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }
}

// MARK: - 省份卡片

private struct NationalPriceCard: View {
    let item: NationalPrice

    private var changeColor: Color {
        if item.isUp { return AppColor.red }
        if item.isDown { return AppColor.green }
        return AppColor.sub
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.region)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                    Text(item.fullName)
                        .font(.system(size: 11))
                        .foregroundColor(AppColor.sub)
                }
                Spacer()
                Text(item.changeText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(changeColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(changeColor.opacity(0.14))
                    .cornerRadius(8)
            }

            HStack(spacing: 8) {
                priceCell("92号", item.priceText("92"), highlighted: true)
                priceCell("95号", item.priceText("95"))
                priceCell("98号", item.priceText("98"))
                priceCell("0号柴油", item.priceText("0"))
            }

            HStack(spacing: 4) {
                Image(systemName: "clock")
                    .font(.system(size: 10))
                Text("价格日期 \(item.date)")
                    .font(.system(size: 11))
                if !item.adjustDate.isEmpty {
                    Text("· 上次调价 \(item.adjustDate) \(item.changeText)")
                        .font(.system(size: 11))
                }
                Spacer()
            }
            .foregroundColor(AppColor.sub)
        }
        .padding(14)
        .background(AppColor.card)
        .cornerRadius(18)
    }

    private func priceCell(_ title: String, _ value: String, highlighted: Bool = false) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(AppColor.sub)
            Text(value)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(highlighted ? AppColor.orangeLight : .white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
    }
}

// MARK: - 下拉回弹 & HUD

private struct SearchAlwaysBounce: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.scrollBounceBehavior(.always, axes: .vertical)
        } else {
            content
        }
    }
}

private struct SearchHUDView: View {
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
        .padding(.horizontal, 32)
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
