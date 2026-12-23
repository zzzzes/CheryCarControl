import Foundation

/// App 写、小组件读的最小车况快照。
/// 不含 VIN 全号、token、经纬度；id 只用 VIN 后六位，供深链与小组件选车定位。
struct CarSnapshot: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var plate: String
    var platform: String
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
    static let appGroup = "group.com.example.CheryCarDemo"
    static let fileName = "snapshots.json"

    /// App Group 不可用时退回各自容器：此时小组件读不到 App 写的数据，会显示空态。
    /// 必须探测可写性，因为无 entitlement 的进程可能拿到不可写的 Group Container 路径。
    static let directory: URL = {
        if let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
           (try? FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)) != nil,
           FileManager.default.isWritableFile(atPath: shared.path) {
            return shared
        }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WidgetSnapshot", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let fileURL = directory.appendingPathComponent(fileName)

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func load() -> [String: CarSnapshot] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        guard let list = try? decoder.decode([CarSnapshot].self, from: data) else {
            try? FileManager.default.moveItem(
                at: fileURL,
                to: fileURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))"))
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    static func allSnapshots() -> [CarSnapshot] {
        load().values.sorted { $0.fetchedAt > $1.fetchedAt }
    }

    enum StoreError: Error { case notWritable, encodeFailed }

    static func save(_ snapshots: [String: CarSnapshot]) throws {
        guard let data = try? encoder.encode(Array(snapshots.values)) else { throw StoreError.encodeFailed }
        try data.write(to: fileURL, options: .atomic)
    }

    @discardableResult
    static func merge(_ snapshot: CarSnapshot) throws -> [String: CarSnapshot] {
        var all = load()
        all[snapshot.id] = snapshot
        try save(all)
        return all
    }

    static func snapshot(for id: String?) -> CarSnapshot? {
        let all = load()
        if let id, !id.isEmpty, let matched = all[id] {
            return matched
        }
        return all.values.max { $0.fetchedAt < $1.fetchedAt }
    }

    static func defaultSnapshot() -> CarSnapshot? {
        snapshot(for: nil)
    }
}
