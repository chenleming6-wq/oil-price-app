import SwiftUI

/// 应用入口（iOS 16+）
@main
struct OilPriceApp: App {
    var body: some Scene {
        WindowGroup {
            PriceHomeView()
                .preferredColorScheme(.dark)
        }
    }
}
