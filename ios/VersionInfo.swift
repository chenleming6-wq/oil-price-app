import SwiftUI

/// 版本信息：统一从 App 包 Info.plist 读取，不再写死 1.0
enum AppVersion {
    static var marketing: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.4"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    /// 展示文案，如「版本 1.2.0 (51680)」
    static var displayText: String {
        "版本 \(marketing) (\(build))"
    }

    static var shortText: String {
        "v\(marketing)"
    }

    static func isCurrent(_ version: String) -> Bool {
        marketing.compare(version, options: .numeric) == .orderedSame
    }
}

struct ReleaseNote: Identifiable {
    let version: String
    let date: String
    let title: String
    let items: [String]

    var id: String { version }
}

enum ReleaseHistory {
    static let all: [ReleaseNote] = [
        ReleaseNote(
            version: "1.3.4",
            date: "2027-01-01",
            title: "超 8 小时自动联网更新",
            items: [
                "新增前台定时检查：App 一直开着停留超过 8 小时，也会自动联网获取最新现价与机构测算并重新计时",
                "切回前台时若缓存已超过 8 小时或跨调价窗口，立即自动联网更新；未满 8 小时仍优先读缓存"
            ]
        ),
        ReleaseNote(
            version: "1.3.3",
            date: "2027-01-01",
            title: "8 小时缓存与下拉按住 3 秒强刷",
            items: [
                "现价与机构测算缓存保留 8 小时：打开、回前台、切省、普通下拉松手在有效期内直接读缓存不联网，右上角显示「缓存 HH:mm」",
                "下拉并按住不松手满 3 秒触发强制联网获取最新数据：顶部浮层实时显示剩余秒数进度条，松手提前则取消",
                "缓存随调价窗口自动失效（跨窗口即使未满 8 小时也会重新联网），离线兜底旧数据不重置 8 小时计时",
                "首页与预测页同步应用该缓存与手势规则；普通松手触发时提示「已读8h内缓存」"
            ]
        ),
        ReleaseNote(
            version: "1.3.2",
            date: "2027-01-01",
            title: "精简首页说明文案",
            items: [
                "首页油价详情下方「说明」卡片去掉现价来源、备用源切换等冗余说明文字，只保留生效时间与调价周期"
            ]
        ),
        ReleaseNote(
            version: "1.3.1",
            date: "2027-01-01",
            title: "修复启动联网后闪退",
            items: [
                "紧急修复 1.3.0 联网获取预测数据后正则捕获分组下标越界导致的闪退问题",
                "为全部正则分组解析与本地历史数组访问补充下标数量保护，异常数据不再引发崩溃",
                "完整保留 1.3.0 的实时多源机构测算、多源现价互备与自动刷新能力"
            ]
        ),
        ReleaseNote(
            version: "1.3.0",
            date: "2027-01-01",
            title: "下次调价预测实时联网与多源兜底",
            items: [
                "首页「下次调价」下方改为展示实时机构测算：预计上调/下调吨价、每升预计涨跌、原油变化率与政策搁浅提示，不再被单纯数据时间覆盖",
                "预测页重构为实时机构测算卡片：包含吨价/升价区间、计价工作日进度、本省调价后预计价，以及多来源口径交叉对比",
                "预测数据全自动多源联网获取（GitHub 开源日更数据、金投原油网日更测算、60s 开源接口并发互备），不写死任何跨周期预测数值",
                "严格按当前调价窗口过滤预测与缓存：窗口切换后旧预测自动失效；窗口日期跟随实时数据自动校准",
                "现价新增汽车之家实时源，与 QQSUU / xxapi / 金投网共 4 源自动切换；单省、全国、非搁浅涨跌、官方历史轮次均使用真实联网数据并缓存最近一次成功结果",
                "App 回到前台自动刷新（间隔超 60 秒），进入预测页自动联网刷新，历史调价回顾自动追加新周期官方公告结果"
            ]
        ),
        ReleaseNote(
            version: "1.2.0",
            date: "2026-12-25",
            title: "新油价生效修复与更新日志",
            items: [
                "修复 12月24日 24时下调 275/270 元/吨落地后仍显示旧价 7.96：QQSUU 旧缓存未过时自动跳过，改用 xxapi / 金投网最新价（湖南 92 号已更新为 7.75 元）",
                "补齐第 25 轮官方调价记录（全年收官：14涨 8跌 3搁浅），更新 31 省离线快照、地区选择列表与历史走势图",
                "「本轮价格生效时间」改为按调价窗口自动计算，不再写死旧日期",
                "新增版本与更新日志页面（首页右上角 ⋯ 或设置页进入）",
                "版本号改为读取 App 包真实版本，云端每次打包构建号自动递增，不再一直是 1.0"
            ]
        ),
        ReleaseNote(
            version: "1.1.0",
            date: "2026-12-24",
            title: "调价倒计时、上次调价对比与实时源加固",
            items: [
                "下次调价不足 24 小时时显示精确倒计时（如「距离油价调价还剩：13 小时 1 分」），每 30 秒自动跳动，预测页角标同步显示",
                "首页 92 号大价格旁新增「相对上次调整」涨跌小字（+ / - x.xx 元），自动跳过搁浅轮次并支持实时源更新",
                "新增明亮模式（纯白底黑字扁平风），深色 / 明亮一键切换，状态栏颜色跟随主题",
                "首页自动定位一次所在省份，手动定位按钮随时触发；支持手动设默认地区",
                "全国 31 省油价查询与省份 / 城市别名搜索",
                "单省与全国油价多数据源自动切换（QQSUU / xxapi / 金投网），请求不被下拉手势取消"
            ]
        ),
        ReleaseNote(
            version: "1.0.0",
            date: "2026-12-22",
            title: "首个可用版本",
            items: [
                "首页橙色油价卡：92 号大价格 + 95 / 98 / 0 号柴油小卡、下次调价倒计时",
                "油价详情与历史走势图：阶梯折线图、左右滑动查价、多周期切换",
                "油价调整预测页：机构测算汇总、原油变化率、历次调价回顾与涨跌筛选",
                "附近加油站地图检索与距离排序、跳转高德导航",
                "关于信息：由陈乐明设计开发，仅供自用"
            ]
        )
    ]
}

/// 版本与更新日志页面
struct VersionLogView: View {
    /// 以 sheet 弹出时显示「关闭」按钮；在设置页 push 进入时用系统返回键
    let showCloseButton: Bool

    @Environment(\.presentationMode) private var presentationMode

    init(showCloseButton: Bool = false) {
        self.showCloseButton = showCloseButton
    }

    var body: some View {
        ZStack {
            AppColor.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 12) {
                    headerCard

                    ForEach(ReleaseHistory.all) { note in
                        releaseCard(note)
                    }

                    Text("由陈乐明设计开发，仅供自用")
                        .font(.system(size: 12))
                        .foregroundColor(AppColor.sub)
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                }
                .padding(16)
            }
        }
        .navigationTitle("更新日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                ThemeToggleButton()
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "fuelpump.fill")
                .font(.system(size: 30))
                .foregroundColor(.white)
                .frame(width: 58, height: 58)
                .background(AppColor.orange)
                .cornerRadius(16)

            VStack(alignment: .leading, spacing: 4) {
                Text("油价查询")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(AppColor.text)
                Text(AppVersion.displayText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(AppColor.orangeLight)
                Text("当前正式版本 · 持续更新")
                    .font(.system(size: 11))
                    .foregroundColor(AppColor.sub)
            }
            Spacer(minLength: 0)
            if showCloseButton {
                Button("关闭") {
                    presentationMode.wrappedValue.dismiss()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AppColor.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AppColor.chip)
                .cornerRadius(8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .darkCard()
    }

    private func releaseCard(_ note: ReleaseNote) -> some View {
        let current = AppVersion.isCurrent(note.version)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("v\(note.version)")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(current ? .white : AppColor.orangeLight)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(current ? AppColor.orange : AppColor.orange.opacity(0.14))
                    .cornerRadius(8)

                Text(note.date)
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.sub)

                Spacer(minLength: 0)

                if current {
                    Text("当前版本")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(AppColor.orange)
                }
            }

            Text(note.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AppColor.text)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(note.items, id: \.self) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(AppColor.orange)
                            .frame(width: 5, height: 5)
                            .padding(.top, 6)
                        Text(item)
                            .font(.system(size: 12.5))
                            .foregroundColor(AppColor.body)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .darkCard()
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(current ? AppColor.orange.opacity(0.45) : Color.clear, lineWidth: 1)
        )
    }
}
