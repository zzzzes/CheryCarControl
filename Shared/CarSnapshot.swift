import Foundation
import Security

/// 跨进程只编码桌面展示字段。选车和深链使用匿名标识。
struct CarSnapshot: Codable, Equatable, Identifiable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case id, name, locked, engineOn, acOn, odometerKm, fuelPercent, batteryPercent
        case rangeKm, tyreWarning, fetchedAt, demo
    }

    var id: String
    var name: String
    var plate: String = ""
    var platform: String = ""
    var locked: Bool?
    var engineOn: Bool?
    var acOn: Bool?
    var odometerKm: Double?
    var fuelPercent: Double?
    var batteryPercent: Double?
    var rangeKm: Double?
    var electricRangeKm: Double?
    var tyreWarning: Bool?
    var tyrePressureKpa: [Double]?
    var dataTime: String?
    var fetchedAt: Date
    var demo: Bool

    var platformName: String {
        switch platform {
        case "0": return "NTSP"
        case "1": return "DTSP"
        case "2": return "STSP"
        default: return "平台 \(platform)"
        }
    }

    var lockText: String {
        switch locked {
        case .some(true): return "已落锁"
        case .some(false): return "未落锁"
        case .none: return "门锁未知"
        }
    }

    var shortLockText: String {
        switch locked {
        case .some(true): return "已锁"
        case .some(false): return "未锁"
        case .none: return "未知"
        }
    }

    var engineText: String {
        switch engineOn {
        case .some(true): return "运行中"
        case .some(false): return "已熄火"
        case .none: return "未知"
        }
    }

    var acText: String {
        switch acOn {
        case .some(true): return "已开启"
        case .some(false): return "已关闭"
        case .none: return "未知"
        }
    }

    var rangeText: String {
        guard let rangeKm else { return "—" }
        return Self.trim(rangeKm)
    }

    var electricRangeText: String? {
        electricRangeKm.map { Self.trim($0) }
    }

    var batteryText: String { batteryPercent.map { Self.trim($0) + "%" } ?? "—" }
    var fuelText: String { fuelPercent.map { Self.trim($0) + "%" } ?? "—" }
    var odometerText: String {
        guard let odometerKm else { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        let formatted = formatter.string(from: NSNumber(value: odometerKm)) ?? Self.trim(odometerKm)
        return "\(formatted) km"
    }

    var fetchedAgo: String {
        let elapsed = Date().timeIntervalSince(fetchedAt)
        if elapsed < 15 { return "刚刚" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: fetchedAt, relativeTo: Date())
    }

    var updatedLabel: String {
        let ago = fetchedAgo
        return ago == "刚刚" ? "刚刚更新" : "更新于\(ago)"
    }

    static func trim(_ value: Double) -> String {
        value.rounded() == value
            ? String(Int(value))
            : String(format: "%.1f", value)
    }

    static func format(kpa: Double?) -> String {
        guard let kpa else { return "—" }
        return String(format: "%.1f", kpa / 100)
    }

    static let placeholder = CarSnapshot(
        id: "000001", name: "瑞虎 8 PLUS", plate: "皖A•••••", platform: "0",
        locked: true, engineOn: false, acOn: false,
        odometerKm: 12345, fuelPercent: 62, batteryPercent: 78, rangeKm: 410, electricRangeKm: 310,
        tyreWarning: false, tyrePressureKpa: [240, 240, 230, 230],
        dataTime: nil, fetchedAt: Date(), demo: true)
}

enum SnapshotStore {
    static let widgetKind = "CarStatus"

    private enum StoreError: Error { case unavailable, invalidSnapshot }

    private static func sharedQuery() throws -> [String: Any] {
        // 模拟器的 AppIdentifierPrefix 可为空，直接使用与签名权限同源的展开值。
        guard let group = Bundle.main.object(forInfoDictionaryKey: "WidgetKeychainAccessGroup") as? String,
              !group.contains("$"), group.hasSuffix(".CheryCarDemo.snapshots")
        else { throw StoreError.unavailable }
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: "CarStatusWidget",
            kSecAttrAccount as String: "snapshots.v1",
        ]
    }

    static func load() throws -> [String: CarSnapshot] {
        var query = try sharedQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let data = item as? Data else { throw StoreError.unavailable }
        let snapshots = try JSONDecoder().decode([String: CarSnapshot].self, from: data)
        return snapshots.filter { id, snapshot in
            id == snapshot.id && !snapshot.demo && id.count == 32 && id.allSatisfy(\.isHexDigit)
        }
    }

    /// 主应用一次替换当前车库，绝不和上一账号或已解绑车辆的缓存合并。
    static func save(_ snapshots: [String: CarSnapshot]) throws {
        guard snapshots.allSatisfy({ id, snapshot in
            id == snapshot.id && !snapshot.demo && id.count == 32 && id.allSatisfy(\.isHexDigit)
        }) else { throw StoreError.invalidSnapshot }
        let query = try sharedQuery()
        if snapshots.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError.unavailable }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(snapshots),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let insert = query.merging(attributes) { _, new in new }
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StoreError.unavailable }
    }

    static func allSnapshots() -> [CarSnapshot] {
        guard let snapshots = try? load() else { return [] }
        return snapshots.values.sorted { $0.fetchedAt > $1.fetchedAt }
    }

    static func snapshot(for id: String?) -> CarSnapshot? {
        guard let all = try? load() else { return nil }
        if let id { return all[id] }
        return all.values.max { $0.fetchedAt < $1.fetchedAt }
    }

    static func defaultSnapshot() -> CarSnapshot? {
        snapshot(for: nil)
    }
}
