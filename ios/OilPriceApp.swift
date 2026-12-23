import SwiftUI

/// 应用入口（iOS 16+）
@main
struct OilPriceApp: App {
    @StateObject private var theme = ThemeManager.shared

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .preferredColorScheme(theme.isLight ? .light : .dark)
                .onAppear {
                    ThemeManager.apply(isLight: theme.isLight)
                }
        }
    }
}
