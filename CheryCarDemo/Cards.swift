import SwiftUI
import CheryVehicleSDK

// MARK: - 四轮胎压与胎温可视化卡片

struct TyreCard: View {
    let health: JSON

    private var tyres: [JSON] { health["tyres"].array ?? [] }

    private var warningText: String {
        switch health["tyre_warning"].boolValue {
        case .some(true): return "胎压告警"
        case .some(false): return "四轮正常"
        case .none: return tyres.isEmpty ? "未解析" : "告警状态未知"
        }
    }

    private var warningTone: Theme.Tone {
        switch health["tyre_warning"].boolValue {
        case .some(true): return .bad
        case .some(false): return .ok
        case .none: return .neutral
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionHeader(title: "胎压与胎温", icon: "gauge.with.dots.needle.33percent")
                StatusChip(text: warningText, tone: warningTone)
            }

            if tyres.count == 4 {
                HStack(spacing: 12) {
                    VStack(spacing: 10) {
                        tyreCell(tyres[0]) // 左前
                        tyreCell(tyres[2]) // 左后
                    }
                    chassisSilhouette
                    VStack(spacing: 10) {
                        tyreCell(tyres[1]) // 右前
                        tyreCell(tyres[3]) // 右后
                    }
                }
                Text("单位 bar · 告警严格按协议原码解析，未知不显示为正常。")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            } else {
                Text("当前车况未包含可解析的四轮胎压字段。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var chassisSilhouette: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.elevatedSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Theme.cardStroke, lineWidth: 1)
                )
            VStack(spacing: 0) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.accent.opacity(0.8))
                    .padding(.top, 10)
                Spacer()
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.tint(.neutral).opacity(0.14))
                    .frame(width: 34, height: 58)
                Spacer()
                Text("车头朝上")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 8)
            }
        }
        .frame(width: 60, height: 152)
    }

    private func tyreCell(_ entry: JSON) -> some View {
        var pressure: Double?
        if case .number(let n) = entry["pressure_kpa"] { pressure = n }
        var temperature: Double?
        if case .number(let n) = entry["temperature_c"] { temperature = n }
        let status = entry["status"].text
        let tone: Theme.Tone = status == "warning" ? .bad : status == "normal" ? .ok : .neutral
        let posName = Self.names[entry["position"].text] ?? "—"
        let conditions = (entry["conditions"].array ?? []).map(\.text)
        let alarmLabel = Self.alarmLabel(for: entry["alarm_name"].text, conditions: conditions, status: status)

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(posName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Circle()
                    .fill(Theme.tint(tone))
                    .frame(width: 6, height: 6)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(CarSnapshot.format(kpa: pressure))
                    .font(Theme.numeric(20, .bold))
                    .foregroundStyle(tone == .bad ? Theme.tint(.bad) : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("bar")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text(temperature.map { "\(Int($0))℃" } ?? "—℃")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(alarmLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(tone == .neutral ? .secondary : Theme.tint(tone))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            tone == .bad ? Theme.tint(.bad).opacity(0.09) : Theme.elevatedSurface,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tone == .bad ? Theme.tint(.bad).opacity(0.35) : Theme.cardStroke, lineWidth: 1)
        )
    }

    /// 完整支持 SDK 全部 16 种胎压告警码（含 10 种复合高危告警），优先组合 `conditions` 输出中文标签。
    private static func alarmLabel(for name: String, conditions: [String], status: String) -> String {
        let conditionMap: [String: String] = [
            "rapid_loss": "急漏气",
            "low_pressure": "低压",
            "high_pressure": "高压",
            "high_temperature": "高温",
            "sensor_fault": "传感器异常",
            "abnormal": "异常",
        ]
        if !conditions.isEmpty {
            var seen = Set<String>()
            let labels = conditions.compactMap { code -> String? in
                guard let zh = conditionMap[code], seen.insert(zh).inserted else { return nil }
                return zh
            }
            if !labels.isEmpty {
                return labels.joined(separator: "·")
            }
        }
        switch name {
        case "normal": return "正常"
        case "low_pressure": return "低压"
        case "high_pressure": return "高压"
        case "rapid_loss": return "急漏气"
        case "high_temp": return "高温"
        case "sensor_fault": return "传感器异常"
        default:
            return status == "warning" ? "异常" : status == "normal" ? "正常" : "未知"
        }
    }

    private static let names = [
        "front_left": "左前",
        "front_right": "右前",
        "rear_left": "左后",
        "rear_right": "右后",
    ]
}

// MARK: - 远程能力清单（严格三态）

struct CapabilityCard: View {
    let car: Car
    let features: JSON
    let permissions: JSON
    @State private var expanded: Bool

    init(car: Car, features: JSON, permissions: JSON, initiallyExpanded: Bool = false) {
        self.car = car
        self.features = features
        self.permissions = permissions
        _expanded = State(initialValue: initiallyExpanded)
    }

    private struct Row: Identifiable {
        let id: String
        let title: String
        let detail: String
        let listed: Bool?
    }

    private var rows: [Row] {
        if car.platform == "2" {
            guard let controls = features["controls"].object else { return [] }
            // 按 permission_code 去重（如 engine 与 remote_start 共享 00779），避免分子大于分母
            var grouped: [String: (keys: [String], listed: Bool?)] = [:]
            for (key, value) in controls {
                let code = value["permission_code"].text
                guard !code.isEmpty else { continue }
                let listed = value["service_listed"].boolValue
                if var existing = grouped[code] {
                    existing.keys.append(key)
                    existing.listed = existing.listed ?? listed
                    grouped[code] = existing
                } else {
                    grouped[code] = ([key], listed)
                }
            }
            return grouped.map { code, entry in
                let titles = entry.keys.sorted().map { Self.stspNames[$0] ?? $0 }
                return Row(
                    id: code,
                    title: titles.joined(separator: " / "),
                    detail: "指令码 \(code)",
                    listed: entry.listed
                )
            }
            .sorted { lhs, rhs in
                if (lhs.listed == true) != (rhs.listed == true) { return lhs.listed == true }
                return lhs.title < rhs.title
            }
        }
        guard let list = features["features"].object else { return [] }
        return ["sunroof", "electric_tailgate", "trunk_unlock"].compactMap { key in
            guard let entry = list[key] else { return nil }
            let remote = entry["remote_listed"].boolValue
            let ble = entry["ble_listed"].boolValue
            // 远程能力状态严格只取 remote_listed，绝不把仅蓝牙项混淆为远程能力
            return Row(
                id: key,
                title: Self.ntspNames[key] ?? key,
                detail: remote == nil && ble == nil ? "权限清单不可用" : "远程 \(Self.word(remote)) · 蓝牙 \(Self.word(ble))",
                listed: remote)
        }
    }

    private static func word(_ value: Bool?) -> String {
        switch value {
        case .some(true): return "列出"
        case .some(false): return "未列出"
        case .none: return "未知"
        }
    }

    private var listedRows: [Row] { rows.filter { $0.listed == true } }

    private var permissionsCount: Int {
        car.platform == "2" ? (permissions["funs"].array?.count ?? 0) : (permissions.array?.count ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Haptics.tap()
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    SectionHeader(
                        title: "远程能力清单",
                        icon: "checklist",
                        trailing: "已识别 \(listedRows.count) 项"
                    )
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
            }
            .buttonStyle(.plain)

            if expanded {
                if rows.isEmpty {
                    Text(features == .null ? "尚未读取权限清单。" : "清单为空或不可解析，所有能力按未知处理。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(rows) { row in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.title).font(.system(size: 14, weight: .medium))
                                    Text(row.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                triStateChip(row.listed)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                Text("清单列出不等于实车具备硬件或账号已授权；未列出也不代表未安装。")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            } else {
                if listedRows.isEmpty {
                    Text(features == .null ? "点击展开查看权限状态" : "权限清单中未列出已识别项")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Text(listedRows.map(\.title).joined(separator: "  ·  "))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.tint(.ok))
                        .lineLimit(2)
                }
            }
        }
        .card()
    }

    @ViewBuilder
    private func triStateChip(_ listed: Bool?) -> some View {
        switch listed {
        case .some(true): StatusChip(text: "清单列出", tone: .ok)
        case .some(false): StatusChip(text: "未列出", tone: .neutral)
        case .none: StatusChip(text: "未知", tone: .warn)
        }
    }

    private static let ntspNames = [
        "sunroof": "天窗",
        "electric_tailgate": "电动尾门",
        "trunk_unlock": "后备箱解锁",
    ]

    private static let stspNames = [
        "lock": "车门锁", "engine": "发动机", "air": "空调", "window": "车窗", "tailgate": "尾门",
        "sunroof": "天窗", "find_car": "寻车", "seat": "座椅", "remote_start": "远程启动",
        "charge_start_stop_control": "充电启停", "charging_port_lock": "充电口锁", "charge_limit": "充电上限",
        "charge_schedule": "预约充电", "travel_schedule": "出行预约", "front_defrosting": "前挡除霜",
        "steering_wheel_control": "方向盘加热",
    ]
}

// MARK: - 小组件预览（支持切换车辆）

struct WidgetPreviewView: View {
    @EnvironmentObject private var service: CarService
    @State private var selectedID: String = ""

    private var availableSnapshots: [CarSnapshot] {
        service.snapshots.values.sorted { $0.fetchedAt > $1.fetchedAt }
    }

    private var activeSnapshot: CarSnapshot {
        availableSnapshots.first(where: { $0.id == selectedID })
            ?? availableSnapshots.first
            ?? .placeholder
    }

    private var selectedCar: Car? {
        service.cars.first(where: { $0.snapshotID == activeSnapshot.id }) ?? service.cars.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(service.demo
                             ? "演示数据不会同步到桌面小组件"
                             : (service.widgetSyncFailed ? "小组件同步失败，请重试" : "已自动同步到桌面小组件"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(service.widgetSyncFailed ? Theme.tint(.warn) : .primary)
                        Text("长按桌面添加「车辆状态」小组件")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if !service.demo, let car = selectedCar {
                        Button {
                            Haptics.tap()
                            Task { await service.syncWidget(for: car) }
                        } label: {
                            if service.busyAction == "刷新车况" {
                                ProgressView().scaleEffect(0.75)
                            } else {
                                Text("立即同步")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                        }
                        .buttonStyle(GhostButtonStyle())
                        .frame(width: 88)
                        .disabled(service.busyAction != nil)
                    }
                }
                .card(padding: 14, radius: 16)

                if availableSnapshots.count > 1 {
                    Picker("预览车辆", selection: $selectedID) {
                        ForEach(availableSnapshots) { item in
                            Text(item.name).tag(item.id)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("小号").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    WidgetSmallView(snapshot: activeSnapshot)
                        .padding(14)
                        .frame(width: 170, height: 170)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.cardStroke))
                        .shadow(color: Theme.cardShadow, radius: 14, y: 6)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("中号").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    WidgetMediumView(snapshot: activeSnapshot)
                        .padding(14)
                        .frame(width: 338, height: 170)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.cardStroke))
                        .shadow(color: Theme.cardShadow, radius: 14, y: 6)
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("桌面小组件")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if selectedID.isEmpty, let first = availableSnapshots.first {
                selectedID = first.id
            }
        }
    }
}

extension JSON {
    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }
}
