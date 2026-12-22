import SwiftUI

/// 底部 Tab：首页 / 附近油站 / 设置
struct RootTabView: View {
    var body: some View {
        TabView {
            PriceHomeView()
                .tabItem {
                    Label("首页", systemImage: "house.fill")
                }

            NearbyStationsView()
                .tabItem {
                    Label("附近油站", systemImage: "fuelpump.fill")
                }

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
        }
        .tint(AppColor.orange)
    }
}
