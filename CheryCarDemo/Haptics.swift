import SwiftUI
import UIKit

/// 轻量触感：车控是物理动作，按下要有反馈。
enum Haptics {
    static let preference = "hapticsEnabled"
    private static var enabled: Bool { UserDefaults.standard.object(forKey: preference) as? Bool ?? true }

    static func tap() {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func commit() {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    static func success() {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func failure() {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}
