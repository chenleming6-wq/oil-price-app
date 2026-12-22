import Foundation
import CoreLocation
import Combine

/// 首页定位状态
enum HomeLocateState: Equatable {
    case idle
    case locating
    case success(String)   // 解析出的省份简称，如「湖南」
    case failed(String)    // 失败原因
}

/// 首页定位服务（兼容 iOS 14）：
/// - 首次启动自动定位一次由首页用 UserDefaults 标记控制；
/// - 之后仅在用户点击定位按钮时触发；
/// - 定位成功后用系统地理编码把经纬度解析为省份简称；
/// - 超时（12 秒）、无权限、失败都会回调 nil，由首页回退到湖南省。
final class HomeLocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var state: HomeLocateState = .idle
    @Published var locatedPlace: String = ""

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var isRequesting = false
    private var completion: ((String?) -> Void)?
    private var timeoutItem: DispatchWorkItem?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// 触发一次定位；completion 回传省份简称，失败回传 nil
    func request(completion: @escaping (String?) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            guard !self.isRequesting else { return }
            self.isRequesting = true
            self.completion = completion
            self.locatedPlace = ""
            self.state = .locating
            self.scheduleTimeout()

            switch self.manager.authorizationStatus {
            case .notDetermined:
                self.manager.requestWhenInUseAuthorization()
            case .authorizedWhenInUse, .authorizedAlways:
                self.manager.requestLocation()
            case .denied, .restricted:
                self.finish(province: nil, reason: "定位权限未开启")
            @unknown default:
                self.finish(province: nil, reason: "定位不可用")
            }
        }
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isRequesting else { return }
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                manager.requestLocation()
            case .denied, .restricted:
                self.finish(province: nil, reason: "定位权限未开启")
            default:
                break
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isRequesting else { return }
            self.geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    guard self.isRequesting else { return }
                    if let placemark = placemarks?.first,
                       let province = HomeLocationService.province(from: placemark) {
                        self.locatedPlace = placemark.locality ?? placemark.name ?? province
                        self.finish(province: province, reason: "")
                    } else {
                        self.finish(province: nil, reason: "无法解析所在地区")
                    }
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let reason: String
        if let clError = error as? CLError {
            switch clError.code {
            case .denied: reason = "定位权限未开启"
            case .locationUnknown: reason = "暂时无法获取位置"
            case .network: reason = "网络异常，定位失败"
            default: reason = "定位失败"
            }
        } else {
            reason = "定位失败"
        }
        finish(province: nil, reason: reason)
    }

    // MARK: - 内部

    private func scheduleTimeout() {
        timeoutItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.finish(province: nil, reason: "定位超时")
        }
        timeoutItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: item)
    }

    private func finish(province: String?, reason: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isRequesting else { return }
            self.isRequesting = false
            self.timeoutItem?.cancel()
            self.timeoutItem = nil
            if let province = province {
                self.state = .success(province)
            } else {
                self.state = .failed(reason.isEmpty ? "定位失败" : reason)
            }
            let callback = self.completion
            self.completion = nil
            callback?(province)
        }
    }

    /// 从地理编码结果里提取省份简称，兼容「湖南省」「北京市」「内蒙古自治区」等
    private static func province(from placemark: CLPlacemark) -> String? {
        let candidates: [String] = [placemark.administrativeArea, placemark.subAdministrativeArea, placemark.locality, placemark.name]
            .compactMap { $0 }
        for raw in candidates {
            let short = ProvinceDirectory.shortName(raw)
            if ProvinceDirectory.order.contains(short) { return short }
            for name in ProvinceDirectory.order where raw.hasPrefix(name) || short.hasPrefix(name) {
                return name
            }
        }
        return nil
    }
}
