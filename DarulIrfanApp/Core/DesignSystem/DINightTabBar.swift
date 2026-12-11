import UIKit

/// The tab bar at night (D2): a deep emerald glass, rgba(3, 48, 41, 0.86),
/// the names and icons in #F3EEE2 and the chosen one in #8FE3BF. By day the
/// bar keeps the system's own look and the app's tint.
enum DINightTabBar {
    static let nightFill = UIColor(red: 3 / 255, green: 48 / 255, blue: 41 / 255, alpha: 0.86)
    static let nightInk = UIColor(red: 0xF3 / 255, green: 0xEE / 255, blue: 0xE2 / 255, alpha: 1)
    static let nightChosen = UIColor(red: 0x8F / 255, green: 0xE3 / 255, blue: 0xBF / 255, alpha: 1)

    static func apply() {
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? nightFill : .clear }
        let ink = UIColor { $0.userInterfaceStyle == .dark ? nightInk : .systemGray }
        let chosen = UIColor { $0.userInterfaceStyle == .dark ? nightChosen : UIColor(red: 0x0B / 255, green: 0x72 / 255, blue: 0x50 / 255, alpha: 1) }
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.normal.iconColor = ink
            layout.normal.titleTextAttributes = [.foregroundColor: ink]
            layout.selected.iconColor = chosen
            layout.selected.titleTextAttributes = [.foregroundColor: chosen]
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }
}
