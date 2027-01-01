import SwiftUI

/// 设置页：版本与数据源说明
struct SettingsView: View {
    @AppStorage("defaultRegionName") private var defaultRegionName = "湖南"
    @ObservedObject private var theme = ThemeManager.shared

    var body: some View {
        CompatNavigationStack {
            ZStack {
                AppColor.bg.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 12) {
                        VStack(spacing: 10) {
                            Image(systemName: "drop.fill")
                                .font(.system(size: 34))
                                .foregroundColor(AppColor.orange)
                            Text("油价查询")
                                .font(.system(size: 18, weight: .semibold))
                            Text(AppVersion.displayText)
                                .font(.system(size: 12))
                                .foregroundColor(AppColor.sub)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                        .darkCard()

                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 12) {
                                settingRow(icon: "mappin.and.ellipse", title: "默认地区", value: "\(defaultRegionName)（首页可搜索切换，点击定位按钮重新定位）")
                                Divider().background(AppColor.line)
                                settingRow(icon: "location.fill", title: "自动定位", value: "首次启动自动定位一次，之后手动点击触发；失败默认湖南")
                                Divider().background(AppColor.line)
                                settingRow(icon: "cloud.fill", title: "油价数据源", value: "QQSUU / xxapi / 金投网 / 汽车之家多源，自动跳过滞后旧价、失败自动换源")
                            }
                            Divider().background(AppColor.line)
                            VStack(alignment: .leading, spacing: 12) {
                                settingRow(icon: "magnifyingglass", title: "全国油价搜索", value: "支持省份、城市搜索全国 31 个地区油价")
                                Divider().background(AppColor.line)
                                settingRow(icon: "arrow.clockwise", title: "刷新方式", value: "每次打开或下拉刷新都获取最新数据")
                                Divider().background(AppColor.line)
                                settingRow(icon: "sun.max.fill", title: "外观模式", value: theme.isLight ? "明亮模式 · 纯白底黑字，iOS 扁平风格" : "深色模式 · 点右上角太阳图标切换明亮模式")
                                Divider().background(AppColor.line)
                                settingRow(icon: "location.circle", title: "附近油站", value: "系统地图检索附近加油站，导航优先使用高德地图")
                            }
                            Divider().background(AppColor.line)
                            NavigationLink(destination: VersionLogView()) {
                                HStack(spacing: 10) {
                                    Image(systemName: "clock.arrow.circlepath")
                                        .foregroundColor(AppColor.orangeLight)
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("版本与更新日志")
                                            .font(.system(size: 14))
                                            .foregroundColor(AppColor.text)
                                        Text("查看各版本改动记录，当前 \(AppVersion.shortText)")
                                            .font(.system(size: 12))
                                            .foregroundColor(AppColor.sub)
                                    }
                                    Spacer()
                                    Text(AppVersion.shortText)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(AppColor.orange)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(AppColor.sub)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(16)
                        .darkCard()

                        Text("由陈乐明设计开发，仅供自用")
                            .font(.system(size: 12))
                            .foregroundColor(AppColor.sub)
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
                .foregroundColor(AppColor.orangeLight)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundColor(AppColor.text)
                Text(value)
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.sub)
            }
            Spacer()
        }
    }
}
