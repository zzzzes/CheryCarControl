import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 视觉系统：三层极简中性层次（浅色冷白 / 深色三阶曜石炭灰）+ 克制皇室蓝 + 暖琥珀同步色 + 等宽数字。
enum Theme {
    enum Tone { case neutral, ok, warn, bad, accent }

    static let accent = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.36, green: 0.51, blue: 0.96, alpha: 1) // #5B82F6
            : UIColor(red: 0.23, green: 0.40, blue: 0.96, alpha: 1) // #3B66F5
    })

    static let accentSecondary = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.26, green: 0.41, blue: 0.88, alpha: 1)
            : UIColor(red: 0.17, green: 0.32, blue: 0.86, alpha: 1)
    })

    /// 页面画布底色：浅色 #F5F6F8，深色 #111317
    static let background = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.067, green: 0.075, blue: 0.090, alpha: 1)
            : UIColor(red: 0.961, green: 0.965, blue: 0.973, alpha: 1)
    })

    /// 主卡片表面：浅色 #FFFFFF，深色 #1A1C22
    static let card = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.102, green: 0.110, blue: 0.133, alpha: 1)
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)
    })

    /// 卡片内嵌交互块 / 圆形图标井：浅色 #F3F4F6，深色 #23262E
    static let elevatedSurface = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.137, green: 0.149, blue: 0.180, alpha: 1)
            : UIColor(red: 0.953, green: 0.957, blue: 0.965, alpha: 1)
    })

    static let cardStroke = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.065)
            : UIColor.black.withAlphaComponent(0.04)
    })

    static let cardShadow = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.black.withAlphaComponent(0.28)
            : UIColor.black.withAlphaComponent(0.035)
    })

    /// 同步状态与燃油暖琥珀色 (#D9822B)
    static let amber = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.90, green: 0.58, blue: 0.24, alpha: 1)
            : UIColor(red: 0.85, green: 0.51, blue: 0.17, alpha: 1)
    })

    static let heroGradient = LinearGradient(
        colors: [
            Color(red: 0.09, green: 0.14, blue: 0.28),
            Color(red: 0.18, green: 0.30, blue: 0.72),
            Color(red: 0.07, green: 0.10, blue: 0.18),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func tint(_ tone: Tone) -> Color {
        switch tone {
        case .neutral:
            return Color(uiColor: UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor.white.withAlphaComponent(0.60)
                    : UIColor.black.withAlphaComponent(0.45)
            })
        case .ok:
            return Color(uiColor: UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor(red: 0.22, green: 0.78, blue: 0.52, alpha: 1)
                    : UIColor(red: 0.09, green: 0.60, blue: 0.38, alpha: 1)
            })
        case .warn:
            return amber
        case .bad:
            return Color(uiColor: UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor(red: 0.98, green: 0.38, blue: 0.38, alpha: 1)
                    : UIColor(red: 0.86, green: 0.18, blue: 0.20, alpha: 1)
            })
        case .accent:
            return accent
        }
    }

    static func numeric(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }

    static let corner: CGFloat = 20
}
