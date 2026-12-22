import SwiftUI

/// 设置页：版本与数据源说明
struct SettingsView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 12) {
                        VStack(spacing: 10) {
                            Image(systemName: "fuelpump.fill")
                                .font(.system(size: 34))
                                .foregroundStyle(AppColor.orange)
                            Text("油价查询")
                                .font(.system(size: 18, weight: .semibold))
                            Text("版本 1.0")
                                .font(.system(size: 12))
                                .foregroundStyle(AppColor.sub)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                        .darkCard()

                        VStack(alignment: .leading, spacing: 12) {
                            settingRow(icon: "cloud.fill", title: "油价数据源", value: "QQSUU 主源 + xxapi / 金投网备用，失败自动换源")
                            Divider().background(AppColor.line)
                            settingRow(icon: "magnifyingglass", title: "全国油价搜索", value: "支持省份、城市搜索全国 31 个地区油价")
                            Divider().background(AppColor.line)
                            settingRow(icon: "arrow.clockwise", title: "刷新方式", value: "每次打开、下拉或点击刷新都获取最新数据")
                            Divider().background(AppColor.line)
                            settingRow(icon: "location.fill", title: "附近油站", value: "系统地图检索附近加油站，导航优先使用高德地图")
                        }
                        .padding(16)
                        .darkCard()

                        Text("由陈乐明设计开发，仅供自用")
                            .font(.system(size: 12))
                            .foregroundStyle(AppColor.sub)
                            .padding(.top, 8)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func settingRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(AppColor.orangeLight)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14))
                Text(value)
                    .font(.system(size: 12))
                    .foregroundStyle(AppColor.sub)
            }
            Spacer()
        }
    }
}
