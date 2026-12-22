import SwiftUI
import Foundation

/// 一个调价周期对应的价格记录（如 2026-11-27 ~ 2026-12-22）
struct PricePeriodRecord: Identifiable {
    let id: Int
    let start: String
    let end: String
    /// 顺序：[92号, 95号, 98号, 0号柴油]
    let prices: [Double]
    let isLatest: Bool

    /// 从 24 期历史价格里按「实际调价」切分周期：搁浅窗口与上一期合并，最新一期截止到今天
    static func build(from history: [[Double]]) -> [PricePeriodRecord] {
        guard !history.isEmpty else { return [] }
        let dates = SampleData.historyDates

        // 找出价格真正发生变化（含首期）的下标
        var changeIndices: [Int] = [0]
        for i in 1..<history.count {
            let prev = history[i - 1]
            let cur = history[i]
            var changed = false
            for c in 0..<min(prev.count, cur.count) where abs(cur[c] - prev[c]) > 0.0001 {
                changed = true
                break
            }
            if changed { changeIndices.append(i) }
        }

        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())

        var result: [PricePeriodRecord] = []
        for (pos, startIdx) in changeIndices.enumerated() {
            guard startIdx < dates.count else { continue }
            let start = dates[startIdx]
            var end: String
            if pos == changeIndices.count - 1 {
                end = today
            } else {
                let nextIdx = changeIndices[pos + 1]
                let nextStart = nextIdx < dates.count ? dates[nextIdx] : today
                if let nextDate = formatter.date(from: nextStart),
                   let prevDay = calendar.date(byAdding: .day, value: -1, to: nextDate) {
                    end = formatter.string(from: prevDay)
                } else {
                    end = nextStart
                }
            }
            if end < start { end = start }
            result.append(
                PricePeriodRecord(
                    id: startIdx,
                    start: start,
                    end: end,
                    prices: history[startIdx],
                    isLatest: pos == changeIndices.count - 1
                )
            )
        }
        return Array(result.reversed())
    }
}

struct HistoryView: View {
    let region: RegionPrices
    /// 进入页面时按地区算一次调价周期记录，拖动图表时不再重复计算
    private let records: [PricePeriodRecord]

    @State private var period = "近一年"
    @State private var fuelKey = "92"
    /// 当前左右滑动选中的点（对应 values / visibleDates 下标）；nil 表示未选中
    @State private var selectedIndex: Int?

    init(region: RegionPrices) {
        self.region = region
        self.records = PricePeriodRecord.build(from: region.history)
    }

    private let fuelKeys = ["92", "95", "98", "0"]
    private let recordLabels = ["92号", "95号", "98号", "0号柴油"]

    private var sliceStart: Int {
        let count = SampleData.periodCounts[period] ?? SampleData.historyDates.count
        return max(0, SampleData.historyDates.count - count)
    }

    private var visibleDates: [String] {
        Array(SampleData.historyDates[sliceStart...])
    }

    private var values: [Double] {
        let index = ["92": 0, "95": 1, "98": 2, "0": 3][fuelKey] ?? 0
        return Array(region.history[sliceStart...].map { $0[index] })
    }

    private var percent: Double {
        guard let first = values.first, let last = values.last, first != 0 else { return 0 }
        return (last - first) / first * 100
    }

    private var fuelLabel: String {
        fuelKey == "0" ? "0号柴油" : "\(fuelKey)号汽油"
    }

    private var shortFuelLabel: String {
        fuelKey == "0" ? "0号柴油" : "\(fuelKey)号"
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 3) {
                ForEach(SampleData.periods, id: \.self) { item in
                    Button {
                        period = item
                    } label: {
                        Text(item)
                            .font(.system(size: 12))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(item == period ? AppColor.orange : Color.clear)
                            .foregroundColor(item == period ? .white : AppColor.sub)
                            .cornerRadius(9)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .darkCard()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button {
                        if let index = fuelKeys.firstIndex(of: fuelKey) {
                            fuelKey = fuelKeys[(index + 1) % fuelKeys.count]
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.left.arrow.right")
                                .foregroundColor(AppColor.orangeLight)
                            Text("\(fuelLabel)价格走势")
                                .font(.system(size: 15, weight: .semibold))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11))
                                .foregroundColor(AppColor.sub)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text((percent >= 0 ? "↗ +" : "↘ ") + String(format: "%.2f%%", percent))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(percent >= 0 ? AppColor.red : AppColor.green)
                }

                // 选中提示条：左右滑动图表时显示「日期 + 油品 + 价格」，右侧 × 可取消选中
                selectionBar

                StepChartView(values: values, selectedIndex: selectedIndex) { index in
                    selectedIndex = index
                }

                HStack {
                    Text(labels[0])
                    Spacer()
                    Text(labels[1])
                    Spacer()
                    Text(labels[2])
                }
                .font(.system(size: 10))
                .foregroundColor(.gray)

                Text("左右滑动图表查看历史价格")
                    .font(.system(size: 10))
                    .foregroundColor(AppColor.sub.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 2)
            }
            .padding(14)
            .darkCard()

            // 各调价周期价格记录（最新一期在最上面）
            LazyVStack(spacing: 12) {
                ForEach(records) { record in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("\(record.start) ~ \(record.end)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                            Spacer()
                            if record.isLatest {
                                Text("● 最新")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(AppColor.orangeLight)
                            }
                        }
                        HStack(spacing: 0) {
                            ForEach(0..<4, id: \.self) { index in
                                VStack(spacing: 4) {
                                    Text(recordLabels[index])
                                        .font(.system(size: 11))
                                        .foregroundColor(AppColor.sub)
                                    Text(index < record.prices.count ? record.prices[index].priceText : "—")
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundColor(AppColor.orangeLight)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding(14)
                    .darkCard()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .onChange(of: period) { _ in
            selectedIndex = nil
        }
        .onChange(of: fuelKey) { _ in
            selectedIndex = nil
        }
    }

    @ViewBuilder
    private var selectionBar: some View {
        if let index = selectedIndex, index >= 0, index < visibleDates.count, index < values.count {
            HStack(spacing: 6) {
                Text(visibleDates[index])
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Text(shortFuelLabel)
                    .font(.system(size: 13))
                    .foregroundColor(AppColor.sub)
                Text("¥\(values[index].priceText)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(AppColor.orangeLight)
                Spacer(minLength: 4)
                Button {
                    selectedIndex = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(Color.white.opacity(0.32))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除选中")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.08))
            .cornerRadius(12)
        }
    }

    private var labels: [String] {
        let dates = visibleDates
        guard !dates.isEmpty else { return ["", "", ""] }
        return [dates[0], dates[(dates.count - 1) / 2], dates[dates.count - 1]]
    }
}

private struct StepChartView: View {
    let values: [Double]
    let selectedIndex: Int?
    let onPick: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let rawMin = values.min() ?? 0
            let rawMax = values.max() ?? 1
            let lower = rawMin - 0.22
            let upper = rawMax + 0.22
            let left: CGFloat = 36
            let right: CGFloat = 8
            let top: CGFloat = 20
            let bottom: CGFloat = 22
            let count = max(values.count, 2)

            let x = { (i: Int) -> CGFloat in
                left + CGFloat(i) / CGFloat(count - 1) * (w - left - right)
            }

            let y = { (v: Double) -> CGFloat in
                top + CGFloat((upper - v) / (upper - lower)) * (h - top - bottom)
            }

            let base = h - bottom

            ZStack(alignment: .topLeading) {
                Path { path in
                    for i in 0..<4 {
                        let gy = top + CGFloat(i) * (base - top) / 3
                        path.move(to: CGPoint(x: left, y: gy))
                        path.addLine(to: CGPoint(x: w - right, y: gy))
                    }
                }
                .stroke(AppColor.line, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

                Path { path in
                    path.move(to: CGPoint(x: x(0), y: base))
                    path.addLine(to: CGPoint(x: x(0), y: y(values[0])))
                    for i in 1..<values.count {
                        path.addLine(to: CGPoint(x: x(i), y: y(values[i - 1])))
                        path.addLine(to: CGPoint(x: x(i), y: y(values[i])))
                    }
                    path.addLine(to: CGPoint(x: x(values.count - 1), y: base))
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [AppColor.orange.opacity(0.5), AppColor.orange.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                Path { path in
                    path.move(to: CGPoint(x: x(0), y: y(values[0])))
                    for i in 1..<values.count {
                        path.addLine(to: CGPoint(x: x(i), y: y(values[i - 1])))
                        path.addLine(to: CGPoint(x: x(i), y: y(values[i])))
                    }
                }
                .stroke(AppColor.orangeLight, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))

                Text(rawMax.priceText)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(AppColor.red)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .position(x: 18, y: y(rawMax))

                Text(rawMin.priceText)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(AppColor.green)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .position(x: 18, y: y(rawMin))

                // 选中指示：竖直虚线 + 曲线上的橙色圆点
                if let index = selectedIndex, index >= 0, index < values.count {
                    let px = x(index)
                    let py = y(values[index])

                    Path { path in
                        path.move(to: CGPoint(x: px, y: top - 4))
                        path.addLine(to: CGPoint(x: px, y: base))
                    }
                    .stroke(AppColor.orangeLight.opacity(0.85), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))

                    Circle()
                        .fill(AppColor.orangeLight)
                        .frame(width: 11, height: 11)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.9), lineWidth: 1.5)
                        )
                        .shadow(color: AppColor.orange.opacity(0.6), radius: 4)
                        .position(x: px, y: py)
                }
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .local)
                    .onChanged { value in
                        guard values.count > 1 else { return }
                        let plotWidth = max(1, w - left - right)
                        let ratio = (value.location.x - left) / plotWidth
                        let clamped = min(1, max(0, ratio))
                        let index = Int((clamped * CGFloat(values.count - 1)).rounded())
                        if index != selectedIndex {
                            onPick(index)
                        }
                    }
            )
        }
        .frame(height: 190)
    }
}
