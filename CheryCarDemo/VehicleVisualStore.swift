import Foundation
import UIKit

/// 根据车辆原名选择参数化车模造型。
enum CarBodyStyle: Equatable {
    case suv
    case sedan

    static func defaultStyle(forVehicleName name: String) -> CarBodyStyle {
        let lower = name.lowercased()
        if VehicleVisualStore.isArrizo8(name) || lower.contains("风云a") || lower.contains("轿车") {
            return .sedan
        }
        return .suv
    }
}

/// 内置 3D 车漆涂装（支持深浅色自适应高光）
enum CarPaintFinish: String, CaseIterable, Identifiable {
    case pearlWhite = "pearl_white"
    case glacierSilver = "glacier_silver"
    case auroraBlue = "aurora_blue"
    case emeraldGreen = "emerald_green"
    case obsidianBlack = "obsidian_black"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .pearlWhite: return "珠光白"
        case .glacierSilver: return "钻石银"
        case .auroraBlue: return "极光蓝"
        case .emeraldGreen: return "苍岭绿"
        case .obsidianBlack: return "曜石黑"
        }
    }

    func uiColor(isDark: Bool) -> UIColor {
        switch self {
        case .pearlWhite:
            return isDark
                ? UIColor(red: 0.84, green: 0.87, blue: 0.92, alpha: 1)
                : UIColor(red: 0.93, green: 0.95, blue: 0.97, alpha: 1)
        case .glacierSilver:
            // 2024 款艾瑞泽 8 智版「钻石银」：偏暖的中性银灰，实车并不是高亮冷银。
            return UIColor(red: 0.34, green: 0.345, blue: 0.35, alpha: 1)
        case .auroraBlue:
            return isDark
                ? UIColor(red: 0.16, green: 0.34, blue: 0.66, alpha: 1)
                : UIColor(red: 0.12, green: 0.28, blue: 0.58, alpha: 1)
        case .emeraldGreen:
            return isDark
                ? UIColor(red: 0.14, green: 0.36, blue: 0.34, alpha: 1)
                : UIColor(red: 0.11, green: 0.30, blue: 0.29, alpha: 1)
        case .obsidianBlack:
            return isDark
                ? UIColor(red: 0.15, green: 0.17, blue: 0.21, alpha: 1)
                : UIColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1)
        }
    }

    var metalness: CGFloat {
        switch self {
        case .pearlWhite: return 0.42
        case .glacierSilver: return 0.38
        case .auroraBlue: return 0.72
        case .emeraldGreen: return 0.68
        case .obsidianBlack: return 0.64
        }
    }

    var roughness: CGFloat {
        switch self {
        case .pearlWhite: return 0.18
        case .glacierSilver: return 0.40
        case .auroraBlue: return 0.15
        case .emeraldGreen: return 0.17
        case .obsidianBlack: return 0.12
        }
    }
}

enum VehicleVisualStore {
    /// 识别艾瑞泽 8（含奇瑞云端真实返回的内部车型代号 `M1E_SQRF4J16C_...` / `M1E_...`）。
    static func isArrizo8(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.contains("艾瑞泽")
            || lower.contains("arrizo")
            || lower.hasPrefix("m1e")
            || lower.contains("m1e_")
            || lower.contains("m1e-")
    }

    static func loadPaint(for vin: String) -> CarPaintFinish {
        let key = "vehiclePaint_\(vin)"
        if let raw = UserDefaults.standard.string(forKey: key),
           let paint = CarPaintFinish(rawValue: raw) {
            return paint
        }
        return .glacierSilver
    }

    static func savePaint(_ paint: CarPaintFinish, for vin: String) {
        UserDefaults.standard.set(paint.rawValue, forKey: "vehiclePaint_\(vin)")
    }

    static func loadCustomName(for vin: String) -> String? {
        let key = "vehicleCustomName_\(vin)"
        guard let raw = UserDefaults.standard.string(forKey: key) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func saveCustomName(_ name: String, for vin: String) {
        let key = "vehicleCustomName_\(vin)"
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(trimmed, forKey: key)
        }
    }
}
