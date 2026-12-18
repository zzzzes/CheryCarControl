import SwiftUI
import UIKit

/// 轻量触感：车控是物理动作，按下要有反馈。
enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func commit() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func failure() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}
