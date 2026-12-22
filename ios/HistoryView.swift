import SwiftUI

struct HistoryView: View {
    let region: RegionPrices

    @State private var period = "近一年"
    @State private var fuelKey = "92"

    private let fuelKeys = ["92", "95", "98", "0"]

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

                StepChartView(values: values)

                HStack {
                    Text(labels[0])
                    Spacer()
                    Text(labels[1])
                    Spacer()
                    Text(labels[2])
                }
                .font(.system(size: 10))
                .foregroundColor(.gray)
            }
            .padding(14)
            .darkCard()

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(labels[0]) ~ \(labels[2])")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("● 最新")
                        .font(.system(size: 10))
                        .foregroundColor(AppColor.orangeLight)
                }

                HStack(spacing: 0) {
                    ForEach(region.prices) { item in
                        VStack(spacing: 4) {
                            Text(item.name == "0号柴油" ? "0号柴油" : item.key == "92" ? "92号" : item.key == "95" ? "95号" : "98号")
                                .font(.system(size: 11))
                                .foregroundColor(AppColor.sub)
                            Text(item.price.priceText)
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
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var labels: [String] {
        let dates = visibleDates
        guard !dates.isEmpty else { return ["", "", ""] }
        return [dates[0], dates[(dates.count - 1) / 2], dates[dates.count - 1]]
    }
}

private struct StepChartView: View {
    let values: [Double]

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
            }
        }
        .frame(height: 190)
    }
}
