import SwiftUI

enum AppColor {
    static let orange = Color(uiColor: UIColor(red: 1.0, green: 0.54, blue: 0.0, alpha: 1.0))
    static let orangeLight = Color(uiColor: UIColor(red: 1.0, green: 0.62, blue: 0.11, alpha: 1.0))
    static let card = Color(uiColor: UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0))
    static let line = Color(uiColor: UIColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1.0))
    static let sub = Color(uiColor: UIColor(red: 0.56, green: 0.56, blue: 0.58, alpha: 1.0))
    static let red = Color(uiColor: UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1.0))
    static let green = Color(uiColor: UIColor(red: 0.19, green: 0.82, blue: 0.35, alpha: 1.0))
}

extension View {
    func darkCard() -> some View {
        self
            .background(AppColor.card)
            .cornerRadius(18)
    }
}
