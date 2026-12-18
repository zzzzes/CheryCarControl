import SwiftUI
import CheryVehicleSDK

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
                    Button("完成") { dismiss() }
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
