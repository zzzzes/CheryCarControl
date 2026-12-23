import SwiftUI
import CoreLocation
import MapKit
import CheryVehicleSDK

// 仅供独立开发环境使用。车主版不编译原始参数表单。
#if INTERNAL_TOOLS
/// 只读协议目录浏览器：动作、字段、类型全部来自 SDK 的 control_catalog.json，
/// 支持标量与嵌套 JSON（array / object）参数编辑与离线校验。
struct ControlCatalogView: View {
    let car: Car

    @State private var query = ""
    @State private var selected: ControlItem?
    @Environment(\.dismiss) private var dismiss

    private var items: [ControlItem] {
        ControlCatalog.definitions
            .map { ControlItem(key: $0.key, definition: $0.value) }
            .filter { item in
                guard !query.isEmpty else { return true }
                return item.key.localizedCaseInsensitiveContains(query)
                    || item.definition.label.localizedCaseInsensitiveContains(query)
            }
            .sorted { $0.definition.label < $1.definition.label }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(car.name).font(.headline)
                    Text("\(car.platformName) · \(car.maskedVIN) · 共 \(ControlCatalog.definitions.count) 个协议动作")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("清单直接读取 SDK 协议目录；提交前执行离线参数与平台校验。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)
                .listRowBackground(Theme.card)
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            }

            Section {
                ForEach(items) { item in
                    Button { selected = item } label: { ControlRow(item: item) }
                        .buttonStyle(.plain)
                        .listRowBackground(Theme.card)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .searchable(text: $query, prompt: "搜索动作名或协议键")
        .tint(Theme.accent)
        .navigationTitle("全部协议控制")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
        .sheet(item: $selected) { item in
            NavigationStack { ControlFormView(car: car, item: item) }
        }
    }
}

struct ControlItem: Identifiable {
    let key: String
    let definition: ControlDefinition
    var id: String { key }
}

private struct ControlRow: View {
    let item: ControlItem

    private var hasNested: Bool {
        item.definition.fields.values.contains { ["object", "array"].contains($0.type) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.definition.label)
                    .font(.system(size: 14, weight: .semibold))
                if item.definition.fields.isEmpty {
                    Text("无参数")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.elevatedSurface, in: Capsule())
                } else if hasNested {
                    Text("JSON")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.accent.opacity(0.12), in: Capsule())
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            Text("\(item.key)  ·  \(item.definition.path)")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .contentShape(Rectangle())
    }
}

struct ControlFormView: View {
    let car: Car
    let item: ControlItem

    @EnvironmentObject private var service: CarService
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable {
        case idle
        case sending
        case done(CommandOutcome)
    }

    @State private var values: [String: String] = [:]
    @State private var armed = false
    @State private var phase: Phase = .idle
    @State private var error: String?

    private var definition: ControlDefinition { item.definition }

    private var editableFields: [(key: String, field: ControlField)] {
        definition.fields
            .filter { definition.constants[$0.key] == nil }
            .map { (key: $0.key, field: $0.value) }
            .sorted { lhs, rhs in
                if lhs.field.required != rhs.field.required { return lhs.field.required }
                return lhs.key < rhs.key
            }
    }

    private var canSubmit: Bool {
        guard case .idle = phase else { return false }
        return editableFields.allSatisfy {
            !$0.field.required || !(values[$0.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("动作", value: definition.label)
                LabeledContent("标识", value: item.key)
                LabeledContent("车型平台", value: car.platformName)
                if !definition.notes.isEmpty {
                    Text(definition.notes).font(.caption).foregroundStyle(.secondary)
                }
            }

            if editableFields.isEmpty {
                Section("参数") {
                    Text("该动作没有可编辑参数，提交时使用协议默认值。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("参数") {
                    ForEach(editableFields, id: \.key) { entry in
                        fieldRow(entry.key, entry.field)
                    }
                }
            }

            Section {
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(Theme.tint(.bad))
                }
                if case .done(let outcome) = phase {
                    let tone: Theme.Tone = outcome.succeeded ? .ok : .bad
                    Label(outcome.message, systemImage: outcome.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.tint(tone))
                }

                Toggle("确认这是实验入口，提交一次请求", isOn: $armed)
                    .font(.footnote)
                    .tint(Theme.tint(.warn))

                Button {
                    Task { await send() }
                } label: {
                    HStack {
                        if case .sending = phase { ProgressView().tint(.white).padding(.trailing, 4) }
                        Text(phase == .sending ? "等待回执…" : "提交指令")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .disabled(!canSubmit || !armed)

                if case .done = phase {
                    HStack(spacing: 12) {
                        Button("修改参数再发") {
                            phase = .idle
                            armed = false
                            error = nil
                        }
                        Spacer()
                        Button("完成") { dismiss() }
                    }
                }
            } footer: {
                Text("受理不等于执行成功。若超时或网络异常会保留票据，请在指令记录中查询，切勿重复提交。")
            }

            Section {
                DisclosureGroup("将要发送的 JSON") {
                    Text(preview)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.accent)
        .onAppear(perform: prefill)
        .navigationTitle(definition.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ key: String, _ field: ControlField) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(key).font(.subheadline.monospaced())
                Text(field.type)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.elevatedSurface, in: Capsule())
                if field.required {
                    Text("必填").font(.caption2.weight(.semibold)).foregroundStyle(Theme.tint(.warn))
                }
                Spacer()
                if ["object", "array"].contains(field.type) {
                    Button("填模板") {
                        values[key] = Self.sampleJSON(for: field)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
                }
            }

            if ["object", "array"].contains(field.type) {
                TextEditor(text: binding(key))
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 88)
                    .padding(6)
                    .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text("输入合法 JSON \(field.type == "array" ? "数组 [...]" : "对象 {...}")，提交前将通过 SDK 规则离线校验。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if let options = field.enumValues, !options.isEmpty {
                Picker(key, selection: binding(key)) {
                    Text("未设置").tag("")
                    ForEach(options, id: \.self) { option in
                        Text(option).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            } else {
                TextField(placeholder(for: field), text: binding(key))
                    .keyboardType(field.type == "integer" ? .numberPad : .default)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            if let hint = Self.hints[item.key]?[key] {
                Text(hint).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private func prefill() {
        guard values.isEmpty else { return }
        for entry in editableFields {
            if let value = entry.field.defaultValue, value != .null {
                values[entry.key] = value.text
            } else if entry.field.required && ["object", "array"].contains(entry.field.type) {
                values[entry.key] = Self.sampleJSON(for: entry.field)
            }
        }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(
            get: { values[key] ?? "" },
            set: { values[key] = $0 }
        )
    }

    private func placeholder(for field: ControlField) -> String {
        switch field.type {
        case "integer": return "非负整数"
        case "string": return field.required ? "必填字符串" : "字符串（可留空）"
        default: return field.type
        }
    }

    private var preview: String {
        do {
            let params = try build()
            return try JSON.object(params).compact()
        } catch let formError as FormError {
            return "校验未通过：\(formError.description)"
        } catch {
            return "参数尚未填写完整"
        }
    }

    private func build() throws -> [String: JSON] {
        var out: [String: JSON] = [:]
        for entry in editableFields {
            let raw = (values[entry.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { continue }
            switch entry.field.type {
            case "string":
                out[entry.key] = .string(raw)
            case "integer":
                guard let number = Int(raw), number >= 0 else {
                    throw FormError.invalid("\(entry.key) 需要非负整数")
                }
                out[entry.key] = .number(Double(number))
            case "number":
                guard let number = Double(raw), number.isFinite else {
                    throw FormError.invalid("\(entry.key) 需要有效数字")
                }
                out[entry.key] = .number(number)
            case "boolean":
                out[entry.key] = .bool(raw == "true" || raw == "1")
            case "array":
                guard let parsed = try? JSON.parse(raw), parsed.array != nil else {
                    throw FormError.invalid("\(entry.key) 需要合法的 JSON 数组")
                }
                out[entry.key] = parsed
            case "object":
                guard let parsed = try? JSON.parse(raw), parsed.object != nil else {
                    throw FormError.invalid("\(entry.key) 需要合法的 JSON 对象")
                }
                out[entry.key] = parsed
            default:
                throw FormError.invalid("\(entry.key) 类型不受支持：\(entry.field.type)")
            }
        }
        return out
    }

    private func send() async {
        error = nil
        do {
            let params = try build()
            _ = try ControlCatalog.validatedParameters(
                action: item.key, parameters: params, platform: car.platform)
            // 协议目录是实验/开发入口：涉及解锁、开窗、尾门、天窗、启动/熄火的动作
            // 同样先过本机身份验证（与面板层一致，演示模式跳过）。
            if !service.demo, ControlSafety.isDangerous(action: item.key, params: params) {
                let verified = await UserAuth.verify(reason: "验证身份后提交「\(definition.label)」")
                guard verified else {
                    error = "身份验证未通过，已取消提交"
                    phase = .idle
                    return
                }
            }
            phase = .sending
            let outcome = await service.sendControl(
                action: item.key, label: definition.label, params: params, car: car)
            phase = .done(outcome)
        } catch let formError as FormError {
            error = formError.description
            phase = .idle
        } catch let cheryError as CheryError {
            error = CarService.message(for: cheryError)
            phase = .idle
        } catch {
            self.error = error.localizedDescription
            phase = .idle
        }
    }

    /// 根据协议字段定义自动生成可编辑 JSON 模板。
    private static func sampleJSON(for field: ControlField) -> String {
        let sample = sampleValue(for: field)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(sample),
              let text = String(data: data, encoding: .utf8) else {
            return field.type == "array" ? "[]" : "{}"
        }
        return text
    }

    private static func sampleValue(for field: ControlField) -> JSON {
        if let def = field.defaultValue, def != .null { return def }
        if let first = field.enumValues?.first {
            return field.type == "integer" ? .number(Double(first) ?? 0) : .string(first)
        }
        switch field.type {
        case "array":
            if let item = field.items { return .array([sampleValue(for: item)]) }
            return .array([])
        case "object":
            var dict: [String: JSON] = [:]
            for (k, sub) in (field.fields ?? [:]).sorted(by: { $0.key < $1.key }) {
                dict[k] = sampleValue(for: sub)
            }
            return .object(dict)
        case "integer", "number":
            return .number(0)
        case "boolean":
            return .bool(false)
        default:
            return .string("")
        }
    }

    enum FormError: Error, CustomStringConvertible {
        case invalid(String)
        var description: String {
            switch self {
            case .invalid(let text): return text
            }
        }
    }

    private static let hints: [String: [String: String]] = [
        "window": ["controlType": "0 关闭 / 1 打开 / 2 通风"],
        "air": ["airControlType": "0 关闭 / 1 打开", "times": "字符串，例如 15"],
        "sunroof": ["controlType": "0 关闭 / 1 打开 / 2 通风", "skylightType": "0 普通 / 1 全景"],
        "tailgate": ["controlType": "0 关闭 / 1 打开"],
        "find_car": ["controlType": "1 闪灯 / 2 鸣笛 / 3 鸣笛闪灯"],
        "charge_start_stop_control": ["controlType": "0 停止 / 1 开始"],
        "seat": ["mSeatHeating": "0 关 / 1-3 档位"],
    ]
}

// MARK: - STSP 高级功能（26 项，来自 SDK `STSPFeatures.catalog`）

struct STSPFieldSpec {
    let type: String
    let minimum: Int?
    let maximum: Int?
    let enumValues: [Int]?
    let pattern: String?
}

struct STSPFeatureCase {
    let fields: [String: STSPFieldSpec]
    let required: [String]
    let match: [String: Int]
}

struct STSPFeatureDefinition: Identifiable {
    let key: String
    let label: String
    let summary: String
    let cases: [STSPFeatureCase]
    var id: String { key }

    var hasEditableParameters: Bool {
        cases.contains { !$0.fields.isEmpty }
    }
}

/// 从 SDK 的 `STSPFeatures.catalog` 解析出来的 26 项功能定义与中文名。
enum STSPFeatureCatalog {
    private static let order = [
        "rapid_cool", "rapid_heat", "air_clean", "high_temperature_sterilize", "green_cabin",
        "air_purifier", "pet_mode", "sentinel_mode", "defense_mode", "camping_mode", "nap_mode",
        "vehicle_power", "phev_power", "charging_flap", "charging_port_lock", "charge_limit",
        "charge_schedule", "travel_schedule", "battery_preheat", "welcome_light", "low_beam",
        "cab_overheat", "power_doors", "remote_start", "vehicle_inspection", "scene_control",
    ]

    private static let labels: [String: (title: String, summary: String)] = [
        "rapid_cool": ("快速制冷", "一键快速降温"),
        "rapid_heat": ("快速制热", "一键快速升温"),
        "air_clean": ("空调清洁", "空调蒸发器/风道清洁"),
        "high_temperature_sterilize": ("高温杀菌", "高温消杀座舱"),
        "green_cabin": ("绿色座舱", "座舱空气循环"),
        "air_purifier": ("空气净化", "空气净化器"),
        "pet_mode": ("宠物模式", "车内宠物看护（REMOTE_DOG_MODE）"),
        "sentinel_mode": ("哨兵模式", "驻车哨兵盯防"),
        "defense_mode": ("防御模式", "驻车防御"),
        "camping_mode": ("露营模式", "驻车露营供电/空调"),
        "nap_mode": ("小憩模式", "车内小憩（同一指令，映射与露营相反）"),
        "vehicle_power": ("整车电源", "整车上/下电（非发动机启停）"),
        "phev_power": ("插混电源", "PHEV 上/下电"),
        "charging_flap": ("充电口盖", "开/关充电口盖（不是对外放电）"),
        "charging_port_lock": ("充电口锁", "充电枪锁止"),
        "charge_limit": ("充电上限", "设置 SOC 充电上限（可能立即充电）"),
        "charge_schedule": ("预约充电", "单条预约充电计划或 SOC 分支"),
        "travel_schedule": ("预约出行", "单条预约出行任务"),
        "battery_preheat": ("电池预热", "电池包预热"),
        "welcome_light": ("迎宾灯", "迎宾灯模式 1/2/3"),
        "low_beam": ("近光灯", "近光灯开/关"),
        "cab_overheat": ("座舱过热保护", "过热保护开关与可选温度"),
        "power_doors": ("四门开关", "四门分别 0/1（不是普通门锁）"),
        "remote_start": ("远程启动", "单向远程启动（REMOTE_START_UP）"),
        "vehicle_inspection": ("车辆自检", "提交自检任务，不返回诊断结果"),
        "scene_control": ("场景组合", "场景请求/变更两个 JSON 数组"),
    ]

    static let featureNotes: [String: String] = [
        "charge_schedule": "enabled=1 走预约时段；enabled=0 的 SOC/周期分支可能立即按上限开始充电（SDK 文档提示）。",
        "charge_limit": "soc 0–100；下发后可能立即按上限充电，不只是写配置。",
        "travel_schedule": "cycle 传 \"0\" 或 \"1-3-5\"（1=周一…7=周日）；start_minute 为当天 0–1439 分钟。",
        "battery_preheat": "协议字段是 preOutTime，0/1 与开关字面相反，SDK 已按原映射处理。",
        "scene_control": "两个 JSON 字符串，各最多 32 条，至少一个非空；格式见 SDK 文档。",
        "power_doors": "四门分别为 1 时开启；开启车门会先要求本机身份验证。",
        "remote_start": "只有单向远程启动，没有对应的远程关闭指令。",
    ]

    static let all: [STSPFeatureDefinition] = {
        let features = STSPFeatures.catalog["features"].object ?? [:]
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        var items: [STSPFeatureDefinition] = []
        for (key, raw) in features {
            guard let rawCases = raw.array else { continue }
            let cases: [STSPFeatureCase] = rawCases.compactMap { item in
                guard let fieldMap = item["fields"].object else { return nil }
                var fields: [String: STSPFieldSpec] = [:]
                for (name, spec) in fieldMap {
                    let enums: [Int]? = spec["enum"].array.map { values in
                        values.compactMap { Int($0.text) }
                    }
                    fields[name] = STSPFieldSpec(
                        type: spec["type"].text,
                        minimum: Int(spec["min"].text),
                        maximum: Int(spec["max"].text),
                        enumValues: enums,
                        pattern: spec["pattern"] == .null ? nil : spec["pattern"].text)
                }
                let required = (item["required"].array ?? []).map { $0.text }
                var match: [String: Int] = [:]
                for (matchKey, matchValue) in (item["match"].object ?? [:]) {
                    if let number = Int(matchValue.text) { match[matchKey] = number }
                }
                return STSPFeatureCase(fields: fields, required: required, match: match)
            }
            let info = labels[key] ?? (key, "STSP 开发版功能")
            items.append(STSPFeatureDefinition(key: key, label: info.title, summary: info.summary, cases: cases))
        }
        return items.sorted {
            let lhs = rank[$0.key] ?? Int.max
            let rhs = rank[$1.key] ?? Int.max
            return lhs == rhs ? $0.key < $1.key : lhs < rhs
        }
    }()
}

/// STSP 高级功能列表：只对平台 2 车辆开放，参数来自 SDK 目录，提交前离线校验。
struct STSPFeaturesView: View {
    let car: Car
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: STSPFeatureDefinition?

    private var isSTSP: Bool { car.platform == "2" }

    private var items: [STSPFeatureDefinition] {
        let all = STSPFeatureCatalog.all
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.label.localizedCaseInsensitiveContains(query) || $0.key.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(car.name).font(.headline)
                    Text(isSTSP
                         ? "\(car.platformName) · \(car.maskedVIN) · \(STSPFeatureCatalog.all.count) 项开发版功能"
                         : "\(car.platformName) · \(car.maskedVIN) · 仅 STSP（平台 2）可用")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("仅 STSP（平台 2）可用。参数先经 SDK 离线校验再提交；全部功能未实车验证，部分指令有副作用。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .listRowBackground(Theme.card)
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            }

            if !isSTSP {
                Section {
                    Text("STSP 高级功能仅支持平台 2（STSP）车辆，当前车辆是 \(car.platformName)。换一辆 STSP 车后再试。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(items) { item in
                        Button { selected = item } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(item.label)
                                        .font(.system(size: 14, weight: .semibold))
                                    if !item.hasEditableParameters {
                                        Text("无参数")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Theme.elevatedSurface, in: Capsule())
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                Text("\(item.key)  ·  \(item.summary)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Theme.card)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .searchable(text: $query, prompt: "搜索功能名或标识")
        .tint(Theme.accent)
        .navigationTitle("STSP 高级功能")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
        .sheet(item: $selected) { item in
            NavigationStack { STSPFeatureFormView(car: car, feature: item) }
        }
        .onAppear {
            // 截图/调试：`-open features -feature charge_schedule` 直接打开某个功能表单（仅 STSP 车）。
            guard isSTSP else { return }
            let args = CommandLine.arguments
            if let index = args.firstIndex(of: "-feature"), args.indices.contains(index + 1),
               let match = STSPFeatureCatalog.all.first(where: { $0.key == args[index + 1] }) {
                selected = match
            }
        }
    }
}

/// 单项 STSP 功能参数表单：字段从 SDK 目录生成，按 `match` 选择分支（如 charge_schedule 的
/// enabled=0/1 两种形态），提交前用 `STSPFeatures.command` 做与 SDK 相同的校验。
struct STSPFeatureFormView: View {
    let car: Car
    let feature: STSPFeatureDefinition

    @EnvironmentObject private var service: CarService
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable {
        case idle
        case sending
        case done(CommandOutcome)
    }

    @State private var values: [String: String] = [:]
    @State private var armed = false
    @State private var phase: Phase = .idle
    @State private var error: String?

    private var matchedCase: STSPFeatureCase {
        if let hit = feature.cases.first(where: { item in
            item.match.allSatisfy { key, expected in
                Int((values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) == expected
            }
        }) {
            return hit
        }
        return feature.cases.first ?? STSPFeatureCase(fields: [:], required: [], match: [:])
    }

    private var fieldKeys: [String] {
        let priority = [
            "enabled", "switch_state", "mode", "repeat", "soc", "start_minute", "duration_minutes",
            "task_id", "cycle", "temperature", "left_front", "right_front", "left_rear", "right_rear",
            "requests_json", "changes_json",
        ]
        return matchedCase.fields.keys.sorted { lhs, rhs in
            let l = priority.firstIndex(of: lhs) ?? priority.count
            let r = priority.firstIndex(of: rhs) ?? priority.count
            return l == r ? lhs < rhs : l < r
        }
    }

    private var editableKeys: [String] {
        // 分支由 match 字段决定（如 enabled），不需要用户重复填写时也照常显示，便于切换分支。
        fieldKeys
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("功能", value: feature.label)
                LabeledContent("标识", value: feature.key)
                LabeledContent("车型平台", value: car.platformName)
                Text(feature.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let note = STSPFeatureCatalog.featureNotes[feature.key] {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(Theme.tint(.warn))
                }
            }

            if editableKeys.isEmpty {
                Section("参数") {
                    Text("该功能没有可编辑参数，提交时由 SDK 生成固定指令。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("参数") {
                    ForEach(editableKeys, id: \.self) { key in
                        if let field = matchedCase.fields[key] {
                            fieldRow(key, field)
                        }
                    }
                }
            }

            Section {
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(Theme.tint(.bad))
                }
                if case .done(let outcome) = phase {
                    let tone: Theme.Tone = outcome.succeeded ? .ok : .bad
                    Label(outcome.message, systemImage: outcome.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.tint(tone))
                }

                DisclosureGroup("将要发送的指令") {
                    Text(preview)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }

                Toggle("确认这是实验功能，提交一次请求", isOn: $armed)
                    .font(.footnote)
                    .tint(Theme.tint(.warn))

                Button {
                    Task { await send() }
                } label: {
                    HStack {
                        if case .sending = phase { ProgressView().tint(.white).padding(.trailing, 4) }
                        Text(phase == .sending ? "等待回执…" : "提交指令")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .disabled(!canSubmit || !armed)

                if case .done = phase {
                    HStack(spacing: 12) {
                        Button("修改参数再发") {
                            phase = .idle
                            armed = false
                            error = nil
                        }
                        Spacer()
                        Button("完成") { dismiss() }
                    }
                }
            } footer: {
                Text("受理不等于执行成功。超时或网络异常会保留票据，请在指令记录中查询，切勿重复提交。")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.accent)
        .navigationTitle(feature.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
        .onAppear(perform: prefill)
        .onChange(of: fieldKeys) { _ in ensureDefaults() }
    }

    private var canSubmit: Bool {
        guard case .idle = phase else { return false }
        return true
    }

    @ViewBuilder
    private func fieldRow(_ key: String, _ field: STSPFieldSpec) -> some View {
        let label = Self.fieldLabels[key] ?? key
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                Text(key)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                if matchedCase.required.contains(key) {
                    Text("必填").font(.caption2.weight(.semibold)).foregroundStyle(Theme.tint(.warn))
                }
                Spacer()
                Text(field.type)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.elevatedSurface, in: Capsule())
            }

            if key == "start_minute" {
                DatePicker(
                    "开始时间",
                    selection: timeBinding(key),
                    displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.compact)
            } else if key == "enabled" || key == "switch_state" {
                // 分支开关（如 charge_schedule 的 enabled=0/1 两种报文形态）：
                // 分支内的 enum 只允许当前值，必须始终给 0/1 开关才能切换。
                Toggle(label, isOn: Binding(
                    get: { values[key] == "1" },
                    set: { values[key] = $0 ? "1" : "0" }))
                .tint(Theme.accent)
            } else if field.type == "scene_requests" || field.type == "scene_changes" {
                TextEditor(text: binding(key))
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 76)
                    .padding(6)
                    .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text("JSON 数组字符串，提交前由 SDK 校验结构与条数。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if field.type == "cycle" {
                TextField("0 或 1-3-5", text: binding(key))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } else if key == "repeat", let options = field.enumValues, options.count == 2 {
                Picker(label, selection: binding(key)) {
                    ForEach(options, id: \.self) { option in
                        Text(String(option)).tag(String(option))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } else if let options = field.enumValues, options == [0, 1] {
                Toggle(label, isOn: Binding(
                    get: { values[key] == "1" },
                    set: { values[key] = $0 ? "1" : "0" }))
                .tint(Theme.accent)
            } else if let options = field.enumValues, !options.isEmpty {
                Picker(label, selection: binding(key)) {
                    ForEach(options, id: \.self) { option in
                        Text(String(option)).tag(String(option))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            } else if field.type == "integer" {
                TextField(placeholder(field, key: key), text: binding(key))
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } else {
                TextField(placeholder(field, key: key), text: binding(key))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
        .padding(.vertical, 3)
    }

    private func prefill() {
        guard values.isEmpty else { return }
        values = Self.defaultValues(for: feature.key)
        ensureDefaults()
    }

    private func ensureDefaults() {
        for key in fieldKeys where values[key] == nil {
            values[key] = Self.fallbackDefault(feature: feature.key, key: key, field: matchedCase.fields[key])
        }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }

    private func timeBinding(_ key: String) -> Binding<Date> {
        Binding(
            get: {
                let minutes = Int(values[key] ?? "") ?? 0
                let base = Calendar.current.startOfDay(for: Date())
                return Calendar.current.date(byAdding: .minute, value: minutes, to: base) ?? base
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                values[key] = String((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            })
    }

    private func placeholder(_ field: STSPFieldSpec, key: String) -> String {
        if let min = field.minimum, let max = field.maximum { return "整数 \(min)…\(max)" }
        switch field.type {
        case "integer": return "整数"
        case "cycle": return "0 或 1-3-5"
        default: return matchedCase.required.contains(key) ? "必填字符串" : "字符串（可留空）"
        }
    }

    private func buildParams() throws -> [String: JSON] {
        var out: [String: JSON] = [:]
        for key in fieldKeys {
            guard let field = matchedCase.fields[key] else { continue }
            let raw = (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty {
                if matchedCase.required.contains(key) { throw CheryError.invalidInput }
                continue
            }
            if field.type == "integer" {
                guard let number = Int(raw) else { throw CheryError.invalidInput }
                out[key] = .number(Double(number))
            } else {
                out[key] = .string(raw)
            }
        }
        return out
    }

    private var preview: String {
        do {
            let params = try buildParams()
            let command = try STSPFeatures.command(feature.key, parameters: params)
            return try command.compact()
        } catch {
            return "参数尚未填写完整或未通过 SDK 校验"
        }
    }

    private func send() async {
        error = nil
        do {
            let params = try buildParams()
            _ = try STSPFeatures.command(feature.key, parameters: params)
            if !service.demo, ControlSafety.isDangerousSTSPFeature(feature.key, params: params) {
                let verified = await UserAuth.verify(reason: "验证身份后提交「\(feature.label)」")
                guard verified else {
                    error = "身份验证未通过，已取消提交"
                    phase = .idle
                    return
                }
            }
            phase = .sending
            let outcome = await service.sendSTSPFeature(
                car: car, feature: feature.key, label: feature.label, params: params)
            phase = .done(outcome)
        } catch let chery as CheryError {
            error = CarService.message(for: chery)
            phase = .idle
        } catch {
            self.error = error.localizedDescription
            phase = .idle
        }
    }

    private static func defaultValues(for feature: String) -> [String: String] {
        switch feature {
        case "charge_schedule":
            return ["enabled": "1", "repeat": "0", "start_minute": "1380", "duration_minutes": "120", "soc": "80"]
        case "travel_schedule":
            return ["enabled": "1", "task_id": "", "start_minute": "420", "cycle": "0"]
        case "charge_limit":
            return ["soc": "80"]
        case "cab_overheat":
            return ["switch_state": "0", "temperature": ""]
        case "welcome_light":
            return ["enabled": "0", "mode": "1"]
        case "power_doors":
            return ["left_front": "0", "right_front": "0", "left_rear": "0", "right_rear": "0"]
        case "scene_control":
            return ["requests_json": "[{\"type\":1,\"value\":0}]", "changes_json": "[]"]
        case "vehicle_inspection", "remote_start":
            return [:]
        default:
            return ["enabled": "0"]
        }
    }

    private static func fallbackDefault(feature: String, key: String, field: STSPFieldSpec?) -> String {
        if field?.type == "integer" {
            if let enums = field?.enumValues, !enums.isEmpty {
                if key == "mode" { return "1" }
                return String(enums[0])
            }
            if key == "soc" { return "80" }
            if key == "start_minute" { return "420" }
            if key == "duration_minutes" { return "120" }
            return "0"
        }
        return ""
    }

    private static let fieldLabels: [String: String] = [
        "enabled": "开启",
        "switch_state": "开启",
        "mode": "模式",
        "repeat": "重复标记",
        "soc": "电量上限 SOC",
        "start_minute": "开始时间",
        "duration_minutes": "持续分钟",
        "task_id": "任务 ID",
        "cycle": "重复周期",
        "temperature": "温度",
        "left_front": "左前门",
        "right_front": "右前门",
        "left_rear": "左后门",
        "right_rear": "右后门",
        "requests_json": "请求列表 JSON",
        "changes_json": "变更列表 JSON",
    ]
}

#endif

// MARK: - 行程记录（可视化轨迹地图 + 起终点中文地名 + 里程/时长/均速/油耗）

struct TripRecordView: View {
    let car: Car
    @EnvironmentObject private var service: CarService
    @Environment(\.dismiss) private var dismiss

    @State private var startPlace = ""
    @State private var endPlace = ""
    @State private var geocodedTripKey = ""

    private var data: TripRecordData? { service.tripRecords[car.vin] }
    private var parsed: ParsedTripSummary {
        ParsedTripSummary(
            data: data,
            vehicleState: service.state(for: car),
            odometerKm: service.snapshot(for: car)?.odometerKm
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if car.platform != "1" {
                    unsupportedCard
                } else if data == nil {
                    loadingCard
                } else if let fatal = fatalErrorMessage {
                    errorCard(fatal)
                } else {
                    routeMapCard
                    endpointsCard
                    metricsGridCard
                    if parsed.hasCumulativeStats || parsed.hasSwitchInfo {
                        cumulativeAndStatusCard
                    }
                    if let destination = parsed.coordinates.last, parsed.coordinates.count > 1 {
                        CarDirectionsButton(
                            point: destination,
                            title: "导航到终点",
                            placeName: endPlace.isEmpty ? "行程终点" : endPlace,
                            walking: false
                        )
                        .buttonStyle(GhostButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("行程记录")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await service.loadTripRecord(for: car)
            await resolveEndpoints()
        }
        .task {
            if data == nil {
                await service.loadTripRecord(for: car)
            }
            await resolveEndpoints()
        }
        .onChange(of: data) { _ in
            Task { await resolveEndpoints() }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task {
                        await service.loadTripRecord(for: car)
                        await resolveEndpoints()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
    }

    private var fatalErrorMessage: String? {
        guard let data else { return nil }
        if data.summary == nil, data.detail == nil,
           let err = data.detailError ?? data.summaryError ?? data.settingsError {
            return err
        }
        return nil
    }

    private var unsupportedCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "map")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.secondary)
            Text("当前车型暂不支持行程记录查询")
                .font(.system(size: 15, weight: .semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .card(padding: 16, radius: 18)
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在读取最近一次行程…")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 42)
        .card(padding: 16, radius: 18)
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("暂未获取到行程数据", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(Theme.tint(.warn))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 18)
    }

    // 1. 轨迹地图卡
    private var routeMapCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: "最近一次行驶路线", icon: "point.topleft.down.curvedto.point.bottomright.up")
                if let dateTag = parsed.tripDateTag {
                    Text(dateTag)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            if parsed.coordinates.count >= 2 {
                TripRouteMapView(coordinates: parsed.coordinates)
                    .frame(height: 210)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if let single = parsed.coordinates.first {
                TripRouteMapView(coordinates: [single])
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "location.slash")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("本次行程未上报轨迹点")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("请确认车机或奇瑞 App 中的「定位记录」开关已打开。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
        }
        .card(padding: 14, radius: 20)
    }

    // 2. 从哪里 → 到哪里 起终点卡片
    private var endpointsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 3) {
                    Circle()
                        .fill(Theme.tint(.ok))
                        .frame(width: 10, height: 10)
                        .padding(.top, 4)
                    Rectangle()
                        .fill(Theme.cardStroke)
                        .frame(width: 1.5, height: 30)
                    Circle()
                        .fill(Theme.tint(.bad))
                        .frame(width: 10, height: 10)
                }

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("出发")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.tint(.ok))
                            if let t = parsed.startTimeShort {
                                Text(t)
                                    .font(Theme.numeric(11.5, .medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(startPlace.isEmpty ? (parsed.coordinates.isEmpty ? "未上报起点位置" : "正在解析出发地…") : startPlace)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("到达")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.tint(.bad))
                            if let t = parsed.endTimeShort {
                                Text(t)
                                    .font(Theme.numeric(11.5, .medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(endPlace.isEmpty ? (parsed.coordinates.isEmpty ? "未上报终点位置" : "正在解析目的地…") : endPlace)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .card(padding: 15, radius: 18)
    }

    // 3. 四宫格核心数据（里程、用时、均速、油耗/总里程）
    private var metricsGridCard: some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: cols, spacing: 10) {
            metricTile(
                icon: "road.lanes",
                color: Theme.accent,
                title: "行驶里程",
                value: parsed.distanceValueText,
                unit: parsed.distanceUnitText
            )
            metricTile(
                icon: "clock.fill",
                color: Color(red: 0.48, green: 0.44, blue: 0.96),
                title: "行驶时间",
                value: parsed.durationValueText,
                unit: parsed.durationUnitText
            )
            metricTile(
                icon: "speedometer",
                color: Theme.tint(.ok),
                title: "平均速度",
                value: parsed.avgSpeedValueText,
                unit: parsed.avgSpeedValueText == "—" ? "" : "km/h"
            )
            metricTile(
                icon: parsed.fourthMetricIcon,
                color: Theme.amber,
                title: parsed.fourthMetricTitle,
                value: parsed.fourthMetricValue,
                unit: parsed.fourthMetricUnit
            )
        }
    }

    private func metricTile(icon: String, color: Color, title: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(Theme.numeric(24, .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14, radius: 18)
    }

    // 4. 累计行驶与记录开关状态
    private var cumulativeAndStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if parsed.hasCumulativeStats {
                HStack(spacing: 12) {
                    if let totalDist = parsed.totalDistanceText {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("累计记录里程")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Text(totalDist)
                                .font(Theme.numeric(15, .bold))
                        }
                    }
                    if let totalTime = parsed.totalDurationText {
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("累计行驶时间")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Text(totalTime)
                                .font(Theme.numeric(15, .bold))
                        }
                    }
                }
            }

            if parsed.hasCumulativeStats && parsed.hasSwitchInfo {
                Divider()
            }

            if parsed.hasSwitchInfo {
                HStack(spacing: 8) {
                    if let tripOn = parsed.tripSwitchOn {
                        StatusChip(text: tripOn ? "行程记录已开启" : "行程记录已关闭", tone: tripOn ? .ok : .warn)
                    }
                    if let posOn = parsed.positionSwitchOn {
                        StatusChip(text: posOn ? "定位轨迹已开启" : "定位轨迹已关闭", tone: posOn ? .ok : .neutral)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .card(padding: 14, radius: 18)
    }

    private func resolveEndpoints() async {
        let coords = parsed.coordinates
        guard let first = coords.first, let last = coords.last else {
            startPlace = ""
            endPlace = ""
            geocodedTripKey = ""
            return
        }
        let key = String(format: "%.4f,%.4f->%.4f,%.4f", first.latitude, first.longitude, last.latitude, last.longitude)
        guard geocodedTripKey != key else { return }
        geocodedTripKey = key
        startPlace = ""
        endPlace = ""

        // 串行调用 CLGeocoder，避免 Apple 地理编码并发限流导致起终点退回经纬度
        let s = await PlaceGeocoder.shared.resolve(lat: first.latitude, lon: first.longitude)
        if geocodedTripKey == key {
            startPlace = s
        }
        let e = await PlaceGeocoder.shared.resolve(lat: last.latitude, lon: last.longitude)
        if geocodedTripKey == key {
            endPlace = e
        }
    }
}

// MARK: - 行程字段智能解析（兼容字符串/时间戳、自动校核里程与时长单位）

private struct ParsedTripSummary {
    let coordinates: [CLLocationCoordinate2D]
    let startDate: Date?
    let endDate: Date?
    let distanceKm: Double?
    let durationSeconds: Double?
    let avgSpeedKmh: Double?
    let totalDistanceKm: Double?
    let totalDurationSeconds: Double?
    let tripSwitchOn: Bool?
    let positionSwitchOn: Bool?
    let averageFuel: String?
    let vehicleOdometerKm: Double?

    init(data: TripRecordData?, vehicleState: JSON, odometerKm: Double?) {
        let detail = data?.detail
        let summary = data?.summary
        let settings = data?.settings

        // 1. 解析轨迹点（兼容 lon/lng/longitude 与 lat/latitude）
        var pts: [CLLocationCoordinate2D] = []
        let rawPoints = detail?["points"].array ?? detail?["trackList"].array ?? detail?["gpsList"].array ?? []
        for p in rawPoints {
            let lat = Self.doubleValue(p["lat"]) ?? Self.doubleValue(p["latitude"])
            let lon = Self.doubleValue(p["lon"]) ?? Self.doubleValue(p["lng"]) ?? Self.doubleValue(p["longitude"])
            if let lat, let lon, (-90...90).contains(lat), (-180...180).contains(lon), !(lat == 0 && lon == 0) {
                pts.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
            }
        }
        self.coordinates = pts

        // 2. 解析起止时间（兼容 yyyy-MM-dd HH:mm:ss、ISO8601、秒/毫秒时间戳）
        let sDate = Self.parseDate(detail?["startTime"] ?? summary?["startTime"])
        let eDate = Self.parseDate(detail?["endTime"] ?? summary?["endTime"])
        self.startDate = sDate
        self.endDate = eDate

        // 3. 计算轨迹折线实测距离（用于自动校验服务端 distance 是米还是公里）
        var polylineKm: Double? = nil
        if pts.count >= 2 {
            var meters = 0.0
            for idx in 1..<pts.count {
                let a = CLLocation(latitude: pts[idx - 1].latitude, longitude: pts[idx - 1].longitude)
                let b = CLLocation(latitude: pts[idx].latitude, longitude: pts[idx].longitude)
                let step = a.distance(from: b)
                if step.isFinite, step < 50_000 { meters += step }
            }
            if meters > 10 { polylineKm = meters / 1000.0 }
        }

        // 4. 解析本次行驶时长（优先用 endTime - startTime，精准无单位歧义）
        let rawConsume = Self.doubleValue(summary?["consumeTime"]) ?? Self.doubleValue(detail?["consumeTime"])
        var consumeIsSeconds = false
        var durationSec: Double? = nil
        if let s = sDate, let e = eDate, e > s {
            durationSec = e.timeIntervalSince(s)
            if let rawConsume, rawConsume > 0 {
                let diffAsSeconds = abs(rawConsume - durationSec!)
                let diffAsMinutes = abs(rawConsume * 60 - durationSec!)
                consumeIsSeconds = diffAsSeconds < diffAsMinutes
            }
        } else if let rawConsume, rawConsume > 0 {
            // 无起止时间时：大于 180 且像秒数则按秒，否则奇瑞摘要通常为分钟
            consumeIsSeconds = rawConsume > 360
            durationSec = consumeIsSeconds ? rawConsume : rawConsume * 60
        }
        self.durationSeconds = durationSec

        // 5. 解析本次行驶里程（自动区分公里 vs 米，或回退到轨迹实测里程）
        let rawDist = Self.doubleValue(detail?["distance"]) ?? Self.doubleValue(summary?["distance"])
        var distIsMeters = false
        var distKm: Double? = nil
        if let rawDist, rawDist >= 0 {
            if let poly = polylineKm, poly > 0.2 {
                // 如果原始数比轨迹公里数大 200 倍以上，说明服务端传的是米
                if rawDist / poly > 200 {
                    distIsMeters = true
                    distKm = rawDist / 1000.0
                } else {
                    distKm = rawDist
                }
            } else if let dur = durationSec, dur > 60, rawDist / (dur / 3600.0) > 300 {
                // 换算均速超过 300 km/h 说明单位是米
                distIsMeters = true
                distKm = rawDist / 1000.0
            } else {
                distKm = rawDist
            }
        } else {
            distKm = polylineKm
        }
        self.distanceKm = distKm

        // 6. 平均速度（优先服务端字段，否则用里程 ÷ 时长）
        if let apiSpeed = Self.doubleValue(detail?["avgSpeed"]) ?? Self.doubleValue(detail?["averageSpeed"]) ?? Self.doubleValue(summary?["avgSpeed"]),
           apiSpeed > 0, apiSpeed < 260 {
            self.avgSpeedKmh = apiSpeed
        } else if let km = distKm, let sec = durationSec, km > 0.05, sec >= 60 {
            let speed = km / (sec / 3600.0)
            self.avgSpeedKmh = (speed > 0 && speed < 260) ? speed : nil
        } else {
            self.avgSpeedKmh = nil
        }

        // 7. 累计统计
        if let rawSum = Self.doubleValue(summary?["distanceSum"]), rawSum > 0 {
            self.totalDistanceKm = distIsMeters ? rawSum / 1000.0 : rawSum
        } else {
            self.totalDistanceKm = nil
        }
        if let rawTimeSum = Self.doubleValue(summary?["consumeTimeSum"]), rawTimeSum > 0 {
            self.totalDurationSeconds = consumeIsSeconds ? rawTimeSum : rawTimeSum * 60
        } else {
            self.totalDurationSeconds = nil
        }

        // 8. 记录开关
        self.tripSwitchOn = Self.switchFlag(settings?["switchState"])
        self.positionSwitchOn = Self.switchFlag(settings?["positionSwitchState"])

        // 9. 油耗 / 总里程
        let fuelCandidates = [
            detail?["averageFuel"], summary?["averageFuel"],
            detail?["avgFuel"], detail?["oilConsumption"],
            vehicleState["averageFuel"],
        ]
        var fuelText: String? = nil
        for candidate in fuelCandidates {
            if let v = Self.doubleValue(candidate), v > 0, v < 50 {
                fuelText = String(format: "%.1f", v)
                break
            }
        }
        self.averageFuel = fuelText
        self.vehicleOdometerKm = Self.doubleValue(detail?["mileage"]) ?? odometerKm
    }

    var tripDateTag: String? {
        guard let date = startDate ?? endDate else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f.string(from: date)
    }

    var startTimeShort: String? {
        guard let startDate else { return nil }
        return Self.shortTime(startDate)
    }

    var endTimeShort: String? {
        guard let endDate else { return nil }
        return Self.shortTime(endDate)
    }

    var distanceValueText: String {
        guard let distanceKm else { return "—" }
        return distanceKm >= 100 ? String(format: "%.0f", distanceKm) : String(format: "%.1f", distanceKm)
    }

    var distanceUnitText: String { distanceKm == nil ? "" : "km" }

    var durationValueText: String {
        guard let durationSeconds, durationSeconds > 0 else { return "—" }
        let mins = max(1, Int((durationSeconds / 60.0).rounded()))
        if mins < 60 { return "\(mins)" }
        let h = mins / 60
        let m = mins % 60
        return m == 0 ? "\(h)" : "\(h)h\(m)m"
    }

    var durationUnitText: String {
        guard let durationSeconds, durationSeconds > 0 else { return "" }
        let mins = max(1, Int((durationSeconds / 60.0).rounded()))
        if mins < 60 { return "分钟" }
        return mins % 60 == 0 ? "小时" : ""
    }

    var avgSpeedValueText: String {
        guard let avgSpeedKmh else { return "—" }
        return String(format: "%.1f", avgSpeedKmh)
    }

    var fourthMetricIcon: String { averageFuel != nil ? "fuelpump.fill" : "gauge.with.needle" }
    var fourthMetricTitle: String { averageFuel != nil ? "平均油耗" : "当前总里程" }
    var fourthMetricValue: String {
        if let averageFuel { return averageFuel }
        guard let vehicleOdometerKm else { return "—" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: vehicleOdometerKm)) ?? String(format: "%.0f", vehicleOdometerKm)
    }
    var fourthMetricUnit: String {
        if averageFuel != nil { return "L/100km" }
        return vehicleOdometerKm == nil ? "" : "km"
    }

    var hasCumulativeStats: Bool { totalDistanceKm != nil || totalDurationSeconds != nil }
    var hasSwitchInfo: Bool { tripSwitchOn != nil || positionSwitchOn != nil }

    var totalDistanceText: String? {
        guard let totalDistanceKm else { return nil }
        return String(format: "%.1f km", totalDistanceKm)
    }

    var totalDurationText: String? {
        guard let totalDurationSeconds, totalDurationSeconds > 0 else { return nil }
        let mins = Int((totalDurationSeconds / 60.0).rounded())
        if mins < 60 { return "\(max(1, mins)) 分钟" }
        let h = mins / 60
        let m = mins % 60
        return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
    }

    private static func shortTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    private static func doubleValue(_ json: JSON?) -> Double? {
        guard let json else { return nil }
        switch json {
        case .number(let n): return n.isFinite ? n : nil
        case .string(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(trimmed)
        default: return nil
        }
    }

    private static func switchFlag(_ json: JSON?) -> Bool? {
        guard let json else { return nil }
        switch json {
        case .bool(let b): return b
        case .number(let n): return n == 1 ? true : (n == 0 ? false : nil)
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if t == "1" || t == "true" || t == "on" { return true }
            if t == "0" || t == "false" || t == "off" { return false }
            return nil
        default: return nil
        }
    }

    private static func parseDate(_ json: JSON?) -> Date? {
        guard let json else { return nil }
        if let num = doubleValue(json), num > 1_000_000_000 {
            let seconds = num > 10_000_000_000 ? num / 1000.0 : num
            return Date(timeIntervalSince1970: seconds)
        }
        let text = json.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            formatter.dateFormat = fmt
            if let d = formatter.date(from: text) { return d }
        }
        return nil
    }
}

// MARK: - 行程轨迹地图（MKMapView 封装：蓝色路线折线 + 绿「起」/红「终」标记）

private struct TripRouteMapView: UIViewRepresentable {
    let coordinates: [CLLocationCoordinate2D]

    private var signature: String {
        guard let first = coordinates.first, let last = coordinates.last else { return "" }
        return "\(coordinates.count)|\(first.latitude),\(first.longitude)|\(last.latitude),\(last.longitude)"
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.showsCompass = false
        map.showsScale = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        context.coordinator.lastSignature = signature
        updateRoute(on: map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let sig = signature
        guard context.coordinator.lastSignature != sig else { return }
        context.coordinator.lastSignature = sig
        updateRoute(on: map)
    }

    private func updateRoute(on map: MKMapView) {
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        guard !coordinates.isEmpty else { return }

        if coordinates.count >= 2 {
            let polyline = MKPolyline(coordinates: coordinates, count: coordinates.count)
            map.addOverlay(polyline)

            let startPin = TripEndpointAnnotation(coordinate: coordinates.first!, isStart: true)
            let endPin = TripEndpointAnnotation(coordinate: coordinates.last!, isStart: false)
            map.addAnnotations([startPin, endPin])

            let rect = polyline.boundingMapRect
            if rect.size.width > 10 || rect.size.height > 10 {
                let inset = UIEdgeInsets(top: 38, left: 38, bottom: 38, right: 38)
                map.setVisibleMapRect(rect, edgePadding: inset, animated: false)
            } else if let first = coordinates.first {
                let region = MKCoordinateRegion(
                    center: first,
                    span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)
                )
                map.setRegion(region, animated: false)
            }
        } else if let only = coordinates.first {
            let pin = TripEndpointAnnotation(coordinate: only, isStart: false)
            map.addAnnotation(pin)
            let region = MKCoordinateRegion(
                center: only,
                span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)
            )
            map.setRegion(region, animated: false)
        }
    }

    private final class TripEndpointAnnotation: NSObject, MKAnnotation {
        let coordinate: CLLocationCoordinate2D
        let isStart: Bool
        var title: String? { isStart ? "出发地" : "目的地" }

        init(coordinate: CLLocationCoordinate2D, isStart: Bool) {
            self.coordinate = coordinate
            self.isStart = isStart
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastSignature = ""
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                renderer.strokeColor = UIColor.systemBlue
                renderer.lineWidth = 4.5
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? TripEndpointAnnotation else { return nil }
            let id = pin.isStart ? "tripStart" : "tripEnd"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: id)
            view.annotation = pin
            view.glyphText = pin.isStart ? "起" : "终"
            view.markerTintColor = pin.isStart ? UIColor.systemGreen : UIColor.systemRed
            view.displayPriority = .required
            return view
        }
    }
}
