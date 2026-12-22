import SwiftUI
import UIKit
import Combine
import CoreLocation
import MapKit

struct GasStation: Identifiable {
    let id: String
    let name: String
    let address: String
    let phone: String?
    let distance: CLLocationDistance
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// 定位服务：拿到当前位置后由 MapKit 检索附近加油站
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var location: CLLocation?
    @Published var status: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        status = manager.authorizationStatus
    }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
    }

    func locate() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        location = locations.last
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 单次定位失败忽略；界面会保留示例列表
    }
}

struct NearbyStationsView: View {
    @StateObject private var locationService = LocationService()
    @State private var stations: [GasStation] = []
    @State private var isLoading = false
    @State private var radiusKM: Double = 5
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var usingSample = false
    @State private var sampleNotice = ""
    @State private var lastSearchLocation: CLLocation?

    private let radiusOptions: [Double] = [3, 5, 10]

    var body: some View {
        CompatNavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 12) {
                        if showSearch { searchBar }

                        if isLoading {
                            loadingCard
                        } else if stations.isEmpty {
                            emptyCard(sampleNotice.isEmpty ? "暂无附近油站数据" : sampleNotice)
                        } else {
                            if usingSample { sampleBanner }
                            ForEach(filteredStations) { station in
                                StationCard(station: station)
                            }
                            if filteredStations.isEmpty {
                                emptyCard("没有找到匹配的油站")
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("附近油站")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        ForEach(radiusOptions, id: \.self) { km in
                            Button {
                                radiusKM = km
                                reload()
                            } label: {
                                if km == radiusKM {
                                    Label("\(Int(km))公里", systemImage: "checkmark")
                                } else {
                                    Text("\(Int(km))公里")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "location.circle")
                            Text("\(Int(radiusKM))公里")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(AppColor.orange)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showSearch.toggle() }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(AppColor.orange)
                    }
                }
            }
            .onAppear {
                locationService.start()
                if locationService.status == .denied || locationService.status == .restricted {
                    if stations.isEmpty {
                        useSampleStations(message: "未开启定位权限，已显示示例油站")
                    }
                }
            }
            .onReceive(locationService.$status) { status in
                if status == .denied || status == .restricted {
                    if stations.isEmpty {
                        useSampleStations(message: "未开启定位权限，已显示示例油站")
                    }
                }
            }
            .onReceive(locationService.$location.compactMap { $0 }) { loc in
                if let last = lastSearchLocation, loc.distance(from: last) < 30 { return }
                lastSearchLocation = loc
                search(around: loc)
            }
        }
    }

    private var filteredStations: [GasStation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return stations }
        return stations.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.address.localizedCaseInsensitiveContains(query)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundColor(AppColor.sub)
            TextField("搜索油站名称或地址", text: $searchText)
                .font(.system(size: 14))
                .compatSearchField()
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(AppColor.sub)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppColor.card)
        .cornerRadius(12)
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在查找附近油站…")
                .font(.system(size: 13))
                .foregroundColor(AppColor.sub)
            Spacer()
        }
        .padding(16)
        .darkCard()
    }

    private func emptyCard(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundColor(AppColor.orangeLight)
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(AppColor.sub)
            Spacer()
        }
        .padding(16)
        .darkCard()
    }

    private var sampleBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
            Text(sampleNotice.isEmpty ? "当前为示例油站" : sampleNotice)
            Spacer()
        }
        .font(.system(size: 12))
        .foregroundColor(AppColor.sub)
        .padding(.horizontal, 4)
    }

    /// 用 MapKit 检索当前位置半径内的加油站
    private func search(around location: CLLocation) {
        isLoading = true
        let radius = radiusKM
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "加油站"
        request.region = MKCoordinateRegion(center: location.coordinate,
                                            latitudinalMeters: radius * 2000,
                                            longitudinalMeters: radius * 2000)
        let search = MKLocalSearch(request: request)
        search.start { response, error in
            DispatchQueue.main.async {
                isLoading = false
                guard let response = response, error == nil else {
                    useSampleStations(message: "附近油站搜索失败，已显示示例油站")
                    return
                }
                let maxDistance = radius * 1000
                var result: [GasStation] = []
                for item in response.mapItems {
                    let coordinate = item.placemark.coordinate
                    let itemLocation = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
                    let distance = location.distance(from: itemLocation)
                    guard distance <= maxDistance else { continue }
                    let name = item.name ?? "加油站"
                    let address = item.placemark.title ?? ""
                    let key = "\(coordinate.latitude),\(coordinate.longitude)-\(name)"
                    result.append(GasStation(id: key,
                                             name: name,
                                             address: address,
                                             phone: item.phoneNumber,
                                             distance: distance,
                                             latitude: coordinate.latitude,
                                             longitude: coordinate.longitude))
                }
                result.sort { $0.distance < $1.distance }
                if result.isEmpty {
                    useSampleStations(message: "附近 \(Int(radius)) 公里内未搜到油站，已显示示例油站")
                } else {
                    usingSample = false
                    sampleNotice = ""
                    stations = Array(result.prefix(30))
                }
            }
        }
    }

    private func reload() {
        if let loc = locationService.location {
            search(around: loc)
        } else {
            locationService.locate()
            if locationService.status == .denied || locationService.status == .restricted {
                useSampleStations(message: "未开启定位权限，已显示示例油站")
            }
        }
    }

    /// 定位不可用时的示例数据（参考设计稿）
    private func useSampleStations(message: String) {
        usingSample = true
        sampleNotice = message
        stations = [
            GasStation(id: "sample-1", name: "和顺石油同心加油站", address: "腾飞路二段176号",
                       phone: "0731-88081234", distance: 1300, latitude: 28.2480, longitude: 112.8570),
            GasStation(id: "sample-2", name: "和顺石油杨家湾加油站", address: "望城大道238号",
                       phone: "0731-88082345", distance: 1700, latitude: 28.2520, longitude: 112.8610),
            GasStation(id: "sample-3", name: "中国石化马家河加油站", address: "高塘岭镇仁和社区",
                       phone: nil, distance: 1900, latitude: 28.2560, longitude: 112.8640),
            GasStation(id: "sample-4", name: "中国石化玫瑰园加油站", address: "白沙洲街道马家河村",
                       phone: "0731-88083456", distance: 2200, latitude: 28.2600, longitude: 112.8700),
            GasStation(id: "sample-5", name: "和顺石油雷高加油站", address: "雷锋大道与银星路交汇处",
                       phone: nil, distance: 2600, latitude: 28.2660, longitude: 112.8760)
        ]
    }
}

private struct StationCard: View {
    let station: GasStation

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(station.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("加油站")
                        .font(.system(size: 12))
                        .foregroundColor(AppColor.orangeLight)
                }
                Spacer(minLength: 6)
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(distanceText)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(AppColor.orangeLight)
                        Text("距离")
                            .font(.system(size: 11))
                            .foregroundColor(AppColor.sub)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(AppColor.sub)
                        .padding(.top, 3)
                }
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 12))
                Text(station.address.isEmpty ? "暂无地址信息" : station.address)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundColor(AppColor.sub)

            HStack(spacing: 10) {
                if let phone = station.phone, let url = phoneURL(phone) {
                    Button {
                        UIApplication.shared.open(url)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "phone.fill")
                            Text("电话")
                        }
                        .font(.system(size: 13))
                        .foregroundColor(AppColor.orangeLight)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(16)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button {
                    navigate()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "location.fill")
                        Text("导航")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(AppColor.orange)
                    .cornerRadius(17)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColor.card)
        .cornerRadius(18)
    }

    private var distanceText: String {
        if station.distance >= 1000 {
            return String(format: "%.1fkm", station.distance / 1000)
        }
        return "\(Int(station.distance.rounded()))m"
    }

    private func phoneURL(_ phone: String) -> URL? {
        let allowed = Set("+0123456789")
        let cleaned = String(phone.filter { allowed.contains($0) })
        guard !cleaned.isEmpty else { return nil }
        return URL(string: "tel://\(cleaned)")
    }

    private func navigate() {
        let lat = station.coordinate.latitude
        let lon = station.coordinate.longitude
        let encodedName = station.name
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let source = "OilPriceApp"

        // 默认高德地图导航：依次尝试高德的两个 URL Scheme（scheme 已在 Info.plist 声明）
        let amapURLs = [
            "iosamap://path?sourceApplication=\(source)&dlat=\(lat)&dlon=\(lon)&dname=\(encodedName)&dev=0&t=0",
            "amapuri://route/plan/?sourceApplication=\(source)&dlat=\(lat)&dlon=\(lon)&dname=\(encodedName)&dev=0&t=0"
        ]
        for string in amapURLs {
            if let url = URL(string: string), UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }

        // 未安装高德地图时，回退到系统「地图」导航
        let placemark = MKPlacemark(coordinate: station.coordinate)
        let item = MKMapItem(placemark: placemark)
        item.name = station.name
        let options: [String: Any] = [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
        ]
        _ = item.openInMaps(launchOptions: options)
    }
}
