import SwiftUI
import UIKit

extension Color {
    /// 动态颜色：深色/浅色模式各取一个十六进制色值（0xRRGGBB）
    init(light: UInt32, dark: UInt32, alpha: CGFloat = 1.0) {
        self.init(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        })
    }
}

/// 全局主题：深色（默认）/ 明亮模式（简约白），持久化在 UserDefaults
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()
    static let storageKey = "appLightMode"

    @Published var isLight: Bool {
        didSet {
            UserDefaults.standard.set(isLight, forKey: ThemeManager.storageKey)
            ThemeManager.apply(isLight: isLight)
        }
    }

    private init() {
        isLight = UserDefaults.standard.bool(forKey: ThemeManager.storageKey)
    }

    func toggle() {
        isLight.toggle()
    }

    /// 切换系统界面样式，让动态色、导航栏和 Tab 栏同步变化
    static func apply(isLight: Bool) {
        let style: UIUserInterfaceStyle = isLight ? .light : .dark
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

enum AppColor {
    static let bg = Color(light: 0xF4F4F6, dark: 0x000000)
    static let card = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let line = Color(light: 0xE5E5EA, dark: 0x2C2C2E)
    static let text = Color(light: 0x111113, dark: 0xFFFFFF)
    static let sub = Color(light: 0x6E6E73, dark: 0x8E8E93)
    static let body = Color(light: 0x3A3A3C, dark: 0xB8B8BD)
    /// 搜索框/输入框底色
    static let field = Color(light: 0xF2F2F7, dark: 0x2A2A2C)
    /// 浅色小卡片/标签底色
    static let chip = Color(light: 0xF4F4F7, dark: 0x2A2A2C)
    static let orange = Color(light: 0xE06A00, dark: 0xFF8A00)
    static let orangeLight = Color(light: 0xC75E00, dark: 0xFFA21F)
    static let red = Color(light: 0xD92D20, dark: 0xFF453A)
    static let green = Color(light: 0x15803D, dark: 0x30D158)
    /// 上涨/下调文本色（深色更亮，浅色加深保证白底可读）
    static let up = Color(light: 0xD92D20, dark: 0xFF7A70)
    static let down = Color(light: 0x15803D, dark: 0x4CD87A)
    /// 刷新结果 HUD：深色黑底白字 / 明亮模式白底深字
    static let hudBg = Color(light: 0xFFFFFF, dark: 0x000000, alpha: 0.9)
    static let hudText = Color(light: 0x111113, dark: 0xFFFFFF)
    static let hudStroke = Color(light: 0xE5E5EA, dark: 0xFFFFFF, alpha: 0.08)
    static let hudShadow = Color(light: 0x000000, dark: 0x000000, alpha: 0.22)
}

extension View {
    func darkCard() -> some View {
        self
            .background(AppColor.card)
            .cornerRadius(18)
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(AppColor.line.opacity(0.65), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 2)
    }
}

/// 主题切换按钮：深色时显示太阳（点击进入明亮模式），明亮模式时显示月亮
struct ThemeToggleButton: View {
    @ObservedObject private var theme = ThemeManager.shared

    var body: some View {
        Button {
            theme.toggle()
        } label: {
            Image(systemName: theme.isLight ? "moon.fill" : "sun.max.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(AppColor.orange)
        }
        .accessibilityLabel(theme.isLight ? "切换到深色模式" : "切换到明亮模式")
    }
}
