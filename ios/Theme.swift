import SwiftUI

enum AppColor {
    static let orange = Color(red: 1.0, green: 0.54, blue: 0.0)
    static let orangeLight = Color(red: 1.0, green: 0.62, blue: 0.11)
    static let card = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let line = Color(red: 0.17, green: 0.17, blue: 0.18)
    static let sub = Color(red: 0.56, green: 0.56, blue: 0.58)
    static let red = Color(red: 1.0, green: 0.27, blue: 0.23)
    static let green = Color(red: 0.19, green: 0.82, blue: 0.35)
}

extension View {
    func darkCard() -> some View {
        self
            .background(AppColor.card)
            .cornerRadius(18)
    }
}
