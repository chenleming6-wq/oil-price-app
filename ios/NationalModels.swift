import Foundation

// MARK: - 全国油价模型

/// 全国各省最新油价（92/95/98/0 号柴油，单位元/升）
struct NationalPrice: Identifiable, Equatable {
    let region: String        // 简称，如「湖南」
    let fullName: String      // 全称，如「湖南省」
    let date: String          // 最新价格日期
    let p92: Double
    let p95: Double
    let p98: Double
    let p0: Double
    /// 最近一次实际调价（非搁浅）的涨跌额
    let change92: Double
    let change95: Double
    let change98: Double
    let change0: Double
    let adjustDate: String

    var id: String { region }

    var hasChange: Bool { abs(change92) > 0.0001 }
    var isUp: Bool { change92 > 0.0001 }
    var isDown: Bool { change92 < -0.0001 }
    var changeText: String {
        if !hasChange { return "持平" }
        return (change92 > 0 ? "↑ " : "↓ ") + String(format: "%.2f", abs(change92))
    }

    func priceText(_ key: String) -> String {
        switch key {
        case "92": return p92 > 0 ? String(format: "%.2f", p92) : "—"
        case "95": return p95 > 0 ? String(format: "%.2f", p95) : "—"
        case "98": return p98 > 0 ? String(format: "%.2f", p98) : "—"
        case "0": return p0 > 0 ? String(format: "%.2f", p0) : "—"
        default: return "—"
        }
    }

    func changeText(_ key: String) -> String {
        let value: Double
        switch key {
        case "92": value = change92
        case "95": value = change95
        case "98": value = change98
        case "0": value = change0
        default: value = 0
        }
        if abs(value) <= 0.0001 { return "持平" }
        return (value > 0 ? "↑ +" : "↓ ") + String(format: "%.2f", abs(value))
    }
}

// MARK: - 省份名称与城市别名（搜索用）

enum ProvinceDirectory {
    static let order: [String] = [
        "北京", "天津", "河北", "山西", "内蒙古", "辽宁", "吉林", "黑龙江",
        "上海", "江苏", "浙江", "安徽", "福建", "江西", "山东", "河南",
        "湖北", "湖南", "广东", "广西", "海南", "重庆", "四川", "贵州",
        "云南", "西藏", "陕西", "甘肃", "青海", "宁夏", "新疆"
    ]

    /// 各省主要城市别名，输入城市名也能搜到对应省份油价
    static let cities: [String: [String]] = [
        "北京": ["北京", "朝阳", "海淀"],
        "天津": ["天津", "滨海"],
        "河北": ["石家庄", "唐山", "保定", "邯郸", "廊坊", "秦皇岛", "张家口", "承德", "沧州", "衡水", "邢台"],
        "山西": ["太原", "大同", "临汾", "运城", "长治", "晋中"],
        "内蒙古": ["呼和浩特", "包头", "鄂尔多斯", "赤峰", "呼伦贝尔"],
        "辽宁": ["沈阳", "大连", "鞍山", "锦州", "营口"],
        "吉林": ["长春", "吉林", "延边", "四平"],
        "黑龙江": ["哈尔滨", "大庆", "齐齐哈尔", "牡丹江"],
        "上海": ["上海", "浦东"],
        "江苏": ["南京", "苏州", "无锡", "常州", "南通", "徐州", "扬州"],
        "浙江": ["杭州", "宁波", "温州", "金华", "嘉兴", "绍兴", "台州"],
        "安徽": ["合肥", "芜湖", "蚌埠", "阜阳", "安庆"],
        "福建": ["福州", "厦门", "泉州", "漳州", "莆田"],
        "江西": ["南昌", "赣州", "九江", "上饶", "宜春"],
        "山东": ["济南", "青岛", "烟台", "潍坊", "临沂", "淄博", "济宁"],
        "河南": ["郑州", "洛阳", "开封", "南阳", "新乡", "周口"],
        "湖北": ["武汉", "宜昌", "襄阳", "荆州", "黄石"],
        "湖南": ["长沙", "株洲", "湘潭", "衡阳", "岳阳", "常德", "郴州"],
        "广东": ["广州", "深圳", "珠海", "佛山", "东莞", "中山", "惠州", "汕头", "湛江"],
        "广西": ["南宁", "柳州", "桂林", "北海", "玉林"],
        "海南": ["海口", "三亚", "儋州"],
        "重庆": ["重庆", "万州", "涪陵"],
        "四川": ["成都", "绵阳", "德阳", "宜宾", "泸州", "南充"],
        "贵州": ["贵阳", "遵义", "六盘水", "毕节"],
        "云南": ["昆明", "大理", "丽江", "曲靖", "玉溪"],
        "西藏": ["拉萨", "日喀则", "林芝"],
        "陕西": ["西安", "咸阳", "宝鸡", "榆林", "延安"],
        "甘肃": ["兰州", "天水", "酒泉", "嘉峪关"],
        "青海": ["西宁", "格尔木"],
        "宁夏": ["银川", "石嘴山", "吴忠"],
        "新疆": ["乌鲁木齐", "喀什", "克拉玛依", "伊犁", "库尔勒"]
    ]

    /// 「湖南省」→「湖南」，「新疆维吾尔自治区」→「新疆」，「内蒙古自治区」→「内蒙古」
    static func shortName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["维吾尔自治区", "回族自治区", "壮族自治区", "自治区", "特别行政区", "省", "市"] {
            if name.hasSuffix(suffix), name.count > suffix.count {
                name = String(name.dropLast(suffix.count))
                break
            }
        }
        return name
    }

    static func matches(_ item: NationalPrice, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        let region = item.region.lowercased()
        if item.fullName.lowercased().contains(q) || region.contains(q) || q.contains(region) { return true }
        guard let aliases = cities[item.region] else { return false }
        return aliases.contains { alias in
            let a = alias.lowercased()
            return a.contains(q) || q.contains(a)
        }
    }

    static func sorted(_ rows: [NationalPrice]) -> [NationalPrice] {
        rows.sorted { lhs, rhs in
            let l = order.firstIndex(of: lhs.region) ?? Int.max
            let r = order.firstIndex(of: rhs.region) ?? Int.max
            if l != r { return l < r }
            return lhs.region < rhs.region
        }
    }
}

// MARK: - 内置快照（所有网络接口都不可用时的兜底）

/// 2026-12-11 最新价格快照，来源：金投网数据中心（31 个省级地区）
enum NationalSnapshot {
    static let date = "2026-12-11"

    static let rows: [NationalPrice] = [
        NationalPrice(region: "北京", fullName: "北京市", date: "2026-12-11", p92: 8.02, p95: 8.54, p98: 10.04, p0: 7.74, change92: -0.35, change95: -0.37, change98: -0.37, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "天津", fullName: "天津市", date: "2026-12-11", p92: 8.01, p95: 8.46, p98: 9.96, p0: 7.69, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "河北", fullName: "河北省", date: "2026-12-11", p92: 8.01, p95: 8.46, p98: 9.28, p0: 7.69, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "山西", fullName: "山西省", date: "2026-12-11", p92: 7.96, p95: 8.60, p98: 9.78, p0: 7.76, change92: -0.35, change95: -0.37, change98: -0.37, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "内蒙古", fullName: "内蒙古自治区", date: "2026-12-11", p92: 8.02, p95: 8.52, p98: 9.31, p0: 7.54, change92: -0.35, change95: -0.38, change98: -0.41, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "辽宁", fullName: "辽宁省", date: "2026-12-11", p92: 8.08, p95: 8.64, p98: 9.47, p0: 7.58, change92: -0.36, change95: -0.38, change98: -0.42, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "吉林", fullName: "吉林省", date: "2026-12-11", p92: 7.98, p95: 8.61, p98: 9.38, p0: 7.60, change92: -0.35, change95: -0.38, change98: -0.41, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "黑龙江", fullName: "黑龙江省", date: "2026-12-11", p92: 8.05, p95: 8.59, p98: 9.74, p0: 7.53, change92: -0.35, change95: -0.38, change98: -0.43, change0: -0.35, adjustDate: "2026-11-27"),
        NationalPrice(region: "上海", fullName: "上海市", date: "2026-12-11", p92: 7.98, p95: 8.49, p98: 10.49, p0: 7.67, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "江苏", fullName: "江苏省", date: "2026-12-11", p92: 7.99, p95: 8.49, p98: 10.56, p0: 7.65, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "浙江", fullName: "浙江省", date: "2026-12-11", p92: 7.99, p95: 8.49, p98: 9.99, p0: 7.67, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "安徽", fullName: "安徽省", date: "2026-12-11", p92: 7.97, p95: 8.52, p98: 10.02, p0: 7.73, change92: -0.34, change95: -0.37, change98: -0.37, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "福建", fullName: "福建省", date: "2026-12-11", p92: 7.98, p95: 8.52, p98: 10.02, p0: 7.68, change92: -0.35, change95: -0.37, change98: -0.37, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "江西", fullName: "江西省", date: "2026-12-11", p92: 7.98, p95: 8.56, p98: 10.06, p0: 7.74, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "山东", fullName: "山东省", date: "2026-12-11", p92: 7.98, p95: 8.56, p98: 9.56, p0: 7.60, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "河南", fullName: "河南省", date: "2026-12-11", p92: 8.02, p95: 8.57, p98: 9.22, p0: 7.67, change92: -0.36, change95: -0.38, change98: -0.38, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "湖北", fullName: "湖北省", date: "2026-12-11", p92: 8.03, p95: 8.59, p98: 10.39, p0: 7.68, change92: -0.35, change95: -0.38, change98: -0.18, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "湖南", fullName: "湖南省", date: "2026-12-11", p92: 7.96, p95: 8.47, p98: 9.67, p0: 7.76, change92: -0.35, change95: -0.37, change98: -0.37, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "广东", fullName: "广东省", date: "2026-12-11", p92: 8.04, p95: 8.71, p98: 10.71, p0: 7.69, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "广西", fullName: "广西壮族自治区", date: "2026-12-11", p92: 8.07, p95: 8.72, p98: 10.00, p0: 7.74, change92: -0.36, change95: -0.38, change98: -0.38, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "海南", fullName: "海南省", date: "2026-12-11", p92: 9.13, p95: 9.70, p98: 10.70, p0: 7.77, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "重庆", fullName: "重庆市", date: "2026-12-11", p92: 8.08, p95: 8.53, p98: 10.31, p0: 7.75, change92: -0.35, change95: -0.37, change98: -0.44, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "四川", fullName: "四川省", date: "2026-12-11", p92: 8.11, p95: 8.67, p98: 9.89, p0: 7.73, change92: -0.35, change95: -0.37, change98: -0.43, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "贵州", fullName: "贵州省", date: "2026-12-11", p92: 8.15, p95: 8.61, p98: 9.61, p0: 7.79, change92: -0.35, change95: -0.37, change98: -0.37, change0: -0.37, adjustDate: "2026-11-27"),
        NationalPrice(region: "云南", fullName: "云南省", date: "2026-12-11", p92: 8.16, p95: 8.76, p98: 9.44, p0: 7.76, change92: -0.36, change95: -0.38, change98: -0.38, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "西藏", fullName: "西藏自治区", date: "2026-12-11", p92: 8.89, p95: 9.40, p98: 10.48, p0: 8.22, change92: -0.35, change95: -0.37, change98: -0.42, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "陕西", fullName: "陕西省", date: "2026-12-11", p92: 7.90, p95: 8.35, p98: 9.54, p0: 7.58, change92: -0.35, change95: -0.37, change98: -0.42, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "甘肃", fullName: "甘肃省", date: "2026-12-11", p92: 8.02, p95: 8.56, p98: 9.13, p0: 7.59, change92: -0.35, change95: -0.38, change98: -0.38, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "青海", fullName: "青海省", date: "2026-12-11", p92: 7.97, p95: 8.55, p98: 9.31, p0: 7.61, change92: -0.36, change95: -0.38, change98: -0.42, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "宁夏", fullName: "宁夏回族自治区", date: "2026-12-11", p92: 7.91, p95: 8.36, p98: 9.54, p0: 7.57, change92: -0.35, change95: -0.37, change98: -0.41, change0: -0.36, adjustDate: "2026-11-27"),
        NationalPrice(region: "新疆", fullName: "新疆维吾尔自治区", date: "2026-12-11", p92: 7.82, p95: 8.36, p98: 9.49, p0: 7.46, change92: -0.35, change95: -0.38, change98: -0.43, change0: -0.36, adjustDate: "2026-11-27"),

    ]
}
