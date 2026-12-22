import SwiftUI

/// 底部 Tab：首页 / 全国油价 / 附近油站 / 设置
struct RootTabView: View {
    var body: some View {
        TabView {
            PriceHomeView()
                .tabItem {
                    Label("首页", systemImage: "house.fill")
                }

            CompatNavigationStack {
                NationalSearchView()
            }
            .tabItem {
                Label("全国油价", systemImage: "magnifyingglass")
            }

            NearbyStationsView()
                .tabItem {
                    Label("附近油站", systemImage: "location.fill")
                }

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
        }
        .accentColor(AppColor.orange)
    }
}
