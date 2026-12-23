import SwiftUI
import CheryVehicleSDK

/// 车辆详情页弹出的专属控制面板类型。
enum ControlSheet: String, CaseIterable, Identifiable {
    case lock
    case climate
    case window
    case findCar
    case engine
    case tailgate
    case seat
    case sunroof
    case charge

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lock: return "车门锁"
        case .climate: return "空调与除霜"
        case .window: return "车窗控制"
        case .findCar: return "远程寻车"
        case .engine: return "远程启动"
        case .tailgate: return "尾门与前备箱"
        case .seat: return "座椅舒适"
        case .sunroof: return "天窗与方向盘"
        case .charge: return "充电启停"
        }
    }

    init?(launchName: String) {
        switch launchName.lowercased() {
        case "lock", "door": self = .lock
        case "climate", "air": self = .climate
        case "window": self = .window
        case "findcar", "find_car": self = .findCar
        case "engine": self = .engine
        case "tailgate", "trunk", "frunk": self = .tailgate
        case "seat": self = .seat
        case "sunroof", "steering": self = .sunroof
        case "charge", "charging": self = .charge
        default: return nil
        }
    }
}

struct ControlSheetHost: View {
    let car: Car
    let sheet: ControlSheet
    var presetTemp: Double? = nil
    var presetDefrost: Bool = false

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var service: CarService
    @State private var sending = false
    @State private var outcome: CommandOutcome?

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    switch sheet {
                    case .lock:
                        DoorLockPanel(car: car, sending: $sending, outcome: $outcome)
                    case .climate:
                        ClimatePanel(
                            car: car,
                            sending: $sending,
                            outcome: $outcome,
                            initialTemperature: presetTemp ?? 22,
                            initialDefrost: presetDefrost
                        )
                    case .window:
                        WindowPanel(car: car, sending: $sending, outcome: $outcome)
                    case .findCar:
                        FindCarPanel(car: car, sending: $sending, outcome: $outcome)
                    case .engine:
                        EnginePanel(car: car, sending: $sending, outcome: $outcome)
                    case .tailgate:
                        TailgatePanel(car: car, sending: $sending, outcome: $outcome)
                    case .seat:
                        SeatPanel(car: car, sending: $sending, outcome: $outcome)
                    case .sunroof:
                        SunroofSteeringPanel(car: car, sending: $sending, outcome: $outcome)
                    case .charge:
                        ChargeControlPanel(car: car, sending: $sending, outcome: $outcome)
                    }
                }
                .padding(16)
                .disabled(service.busyAction != nil || sending)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(sheet == .tailgate && car.platform != "0" ? "尾门" : sheet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents(sheet == .seat || sheet == .climate || sheet == .window ? [.medium, .large] : [.medium])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 1. 门锁

private struct DoorLockPanel: View {
    let car: Car
    @Binding var sending: Bool
    @Binding var outcome: CommandOutcome?
    @EnvironmentObject private var service: CarService

    private var locked: Bool? { service.snapshot(for: car)?.locked }

    var body: some View {
        VStack(spacing: 14) {
            SheetInfoBanner(
                icon: locked == false ? "lock.open.fill" : "lock.fill",
                tone: locked == false ? .warn : locked == true ? .ok : .neutral,
                title: "当前门锁：\(service.snapshot(for: car)?.lockText ?? "未知")",
                detail: "解锁前需要验证身份。"
            )
            HStack(spacing: 12) {
                PanelActionButton(title: "整车落锁", icon: "lock.fill", tone: .accent, loading: sending) {
                    Task { await run { await service.lock(car) } }
                }
                PanelActionButton(
                    title: "整车解锁",
                    icon: "lock.open.fill",
                    tone: .warn,
                    loading: sending,
                    confirm: "确认解锁整车车门？",
                    requireAuth: true
                ) {
                    Task { await run { await service.unlock(car) } }
                }
            }
            OutcomeBanner(outcome: outcome)
        }
    }

    private func run(_ op: () async -> CommandOutcome) async {
        sending = true; outcome = nil
        outcome = await op()
        sending = false
    }
}

// MARK: - 2. 空调与除霜（对标哈基瑞滑块 + 快捷温控交互）

private struct ClimatePanel: View {
    let car: Car
    @Binding var sending: Bool
    @Binding var outcome: CommandOutcome?
    @EnvironmentObject private var service: CarService

    @State private var temperature: Double
    @State private var minutes: Int = 15
    @State private var defrostWithAir: Bool
    @State private var backDefrostWithAir: Bool = false

    init(
        car: Car,
        sending: Binding<Bool>,
        outcome: Binding<CommandOutcome?>,
        initialTemperature: Double = 22,
        initialDefrost: Bool = false
    ) {
        self.car = car
        _sending = sending
        _outcome = outcome
        _temperature = State(initialValue: initialTemperature)
        _defrostWithAir = State(initialValue: initialDefrost && car.platform != "2")
    }

    private var isSTSP: Bool { car.platform == "2" }
    private var isDTSP: Bool { car.platform == "1" }
    private var acOn: Bool? { service.snapshot(for: car)?.acOn }
    private var effectiveAirType: String {
        let raw = car.raw["airType"].text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int(raw) { return String(n) }
        return isDTSP ? "1" : "0"
    }

    var body: some View {
        VStack(spacing: 14) {
            // 1. 当前状态横幅
            HStack(spacing: 12) {
                Image(systemName: "snowflake")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(acOn == true ? Theme.accent : .primary)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(acOn == true ? "空调已开启" : (acOn == false ? "空调已关闭" : "空调状态未知"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(isSTSP ? "前挡除霜需单独开启" : "设定温度 16–32℃ · 可同步前挡除霜")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(14)
            .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            // 2. 设定温度大卡 + 蓝色连续滑块 + 预设温度胶囊
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("设定温度")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("\(Int(temperature))")
                                .font(Theme.numeric(34, .bold))
                            Text("°C")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if !isSTSP {
                        HStack(spacing: 6) {
                            ForEach([10, 15, 30], id: \.self) { m in
                                Button("\(m)分") {
                                    Haptics.tap()
                                    minutes = m
                                }
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(minutes == m ? .white : .secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(minutes == m ? Theme.accent : Theme.card, in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Slider(value: $temperature, in: 16...32, step: 1)
                    .tint(Theme.accent)

                HStack(spacing: 8) {
                    ForEach([18, 22, 26], id: \.self) { preset in
                        Button("\(preset)°C") {
                            Haptics.tap()
                            temperature = Double(preset)
                        }
                        .font(Theme.numeric(12, .semibold))
                        .foregroundStyle(Int(temperature) == preset ? Theme.accent : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            Int(temperature) == preset ? Theme.accent.opacity(0.14) : Theme.card,
                            in: Capsule()
                        )
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
            .padding(14)
            .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            // 3. 快捷温控预填与除霜控制（一键温控仅预填温度防误触；STSP 拆分独立开/关前除霜，NTSP/DTSP 支持前后除霜）
            HStack(spacing: 10) {
                quickModeTile(icon: "sun.max", title: "升温 28°", active: Int(temperature) == 28) {
                    temperature = 28
                    if !isSTSP { defrostWithAir = true }
                }
                quickModeTile(icon: "snowflake", title: "降温 18°", active: Int(temperature) == 18) {
                    temperature = 18
                    defrostWithAir = false
                    backDefrostWithAir = false
                }
                if !isSTSP {
                    quickModeTile(
                        icon: "windshield.front.and.heat.waves",
                        title: "前除霜",
                        active: defrostWithAir
                    ) {
                        defrostWithAir.toggle()
                    }
                    quickModeTile(
                        icon: "windshield.rear.and.heat.waves",
                        title: "后除霜",
                        active: backDefrostWithAir
                    ) {
                        backDefrostWithAir.toggle()
                    }
                }
            }

            if isSTSP {
                HStack(spacing: 10) {
                    PanelActionButton(title: "开启前除霜", icon: "windshield.front.and.heat.waves", tone: .warn, loading: sending) {
                        Task {
                            await send(
                                action: "air",
                                label: "开启前挡除霜",
                                params: ["frontDefrosting": .string("1")]
                            )
                        }
                    }
                    PanelActionButton(title: "关闭前除霜", icon: "windshield.front.and.wiper", tone: .neutral, loading: sending) {
                        Task {
                            await send(
                                action: "air",
                                label: "关闭前挡除霜",
                                params: ["frontDefrosting": .string("0")]
                            )
                        }
                    }
                }
            }

            // 4. 底部 50/50 双 CTA
            HStack(spacing: 12) {
                Button {
                    Haptics.tap()
                    Task {
                        var params: [String: JSON] = [
                            "airType": .string(effectiveAirType),
                            "airControlType": .string("0"),
                        ]
                        if isDTSP {
                            params["temperature"] = .string(String(format: "%.1f", temperature))
                            params["times"] = .string(String(minutes))
                        }
                        await send(
                            action: "air",
                            label: "关闭空调",
                            params: params
                        )
                    }
                } label: {
                    Text("关闭空调")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(sending)

                Button {
                    Haptics.tap()
                    Task {
                        await startClimate(
                            temp: Int(temperature),
                            defrost: !isSTSP && defrostWithAir,
                            backDefrost: !isSTSP && backDefrostWithAir,
                            label: "开启空调 \(Int(temperature))℃"
                        )
                    }
                } label: {
                    HStack(spacing: 6) {
                        if sending { ProgressView().tint(.white).scaleEffect(0.8) }
                        Text("设为 \(Int(temperature))°C")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(sending)
            }

            OutcomeBanner(outcome: outcome)

            Text(car.platform == "0"
                 ? "请在通风处使用远程空调。"
                 : "请在通风处使用，关闭空调可能同时熄火。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.top, 2)
        }
    }

    private func quickModeTile(icon: String, title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(active ? Theme.accent : .primary)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(active ? Theme.accent : .secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                active ? Theme.accent.opacity(0.12) : Theme.elevatedSurface,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(active ? Theme.accent.opacity(0.4) : .clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(sending)
    }

    private func startClimate(temp: Int, defrost: Bool, backDefrost: Bool = false, label: String) async {
        var params: [String: JSON] = [
            "airType": .string(effectiveAirType),
            "airControlType": .string("1"),
            "temperature": .string(isDTSP ? String(format: "%.1f", Double(temp)) : String(temp)),
        ]
        if !isSTSP {
            params["times"] = .string(String(minutes))
            if defrost { params["frontDefrosting"] = .string("1") }
            if backDefrost { params["backDefrosting"] = .string("1") }
        }
        await send(action: "air", label: label, params: params)
    }

    private func send(action: String, label: String, params: [String: JSON]) async {
        sending = true; outcome = nil
        do {
            _ = try ControlCatalog.validatedParameters(action: action, parameters: params, platform: car.platform)
            outcome = await service.sendControl(action: action, label: label, params: params, car: car)
        } catch let err as CheryError {
            outcome = CommandOutcome(succeeded: false, message: CarService.message(for: err))
        } catch {
            outcome = CommandOutcome(succeeded: false, message: error.localizedDescription)
        }
        sending = false
    }
}

// MARK: - 3. 车窗

private struct WindowPanel: View {
    let car: Car
    @Binding var sending: Bool
    @Binding var outcome: CommandOutcome?
    @EnvironmentObject private var service: CarService

    private enum TargetWindow: String, CaseIterable, Identifiable {
        case all = "整车四窗"
        case lf = "左前"
        case rf = "右前"
        case lb = "左后"
        case rb = "右后"
        var id: String { rawValue }
        var fieldKey: String? {
            switch self {
            case .all: return nil
            case .lf: return "lfType"
            case .rf: return "rfType"
            case .lb: return "lbType"
            case .rb: return "rbType"
            }
        }
    }

    @State private var target: TargetWindow = .all
    private var supportsSingleWindow: Bool { car.platform == "0" }

    var body: some View {
        VStack(spacing: 14) {
            SheetInfoBanner(
                icon: "rectangle.split.3x1",
                tone: .neutral,
                title: supportsSingleWindow ? "选择车窗" : "全部车窗",
                detail: "操作前请确认车窗附近无人。"
            )

            if supportsSingleWindow {
                VStack(alignment: .leading, spacing: 8) {
                    Text("控制范围")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Picker("控制范围", selection: $target) {
                        ForEach(TargetWindow.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            HStack(spacing: 10) {
                PanelActionButton(title: "关闭", icon: "arrow.up.to.line", tone: .accent, loading: sending) {
                    Task { await sendWindow(mode: 0, modeLabel: "关闭") }
                }
                PanelActionButton(title: "通风", icon: "wind", tone: .ok, loading: sending, confirm: "确认开窗通风？", requireAuth: true) {
                    Task { await sendWindow(mode: 2, modeLabel: "通风") }
                }
                PanelActionButton(
                    title: "打开",
                    icon: "arrow.down.to.line",
                    tone: .warn,
                    loading: sending,
                    confirm: "确认打开\(effectiveTarget.rawValue)？",
                    requireAuth: true
                ) {
                    Task { await sendWindow(mode: 1, modeLabel: "打开") }
                }
            }

            OutcomeBanner(outcome: outcome)
        }
    }

    private var effectiveTarget: TargetWindow {
        supportsSingleWindow ? target : .all
    }

    private func sendWindow(mode: Int, modeLabel: String) async {
        sending = true; outcome = nil
        let params: [String: JSON]
        let label: String
        if let field = effectiveTarget.fieldKey {
            params = [field: .number(Double(mode))]
            label = "\(effectiveTarget.rawValue)窗\(modeLabel)"
        } else {
            params = ["controlType": .string(String(mode))]
            label = "车窗\(modeLabel)"
        }
        do {
            _ = try ControlCatalog.validatedParameters(action: "window", parameters: params, platform: car.platform)
            outcome = await service.sendControl(action: "window", label: label, params: params, car: car)
        } catch let err as CheryError {
            outcome = CommandOutcome(succeeded: false, message: CarService.message(for: err))
        } catch {
            outcome = CommandOutcome(succeeded: false, message: error.localizedDescription)
        }
        sending = false
    }
}

// MARK: - 4. 寻车

private struct FindCarPanel: View {
    let car: Car
    @Binding var sending: Bool
    @Binding var outcome: CommandOutcome?
    @EnvironmentObject private var service: CarService

    private var isDTSP: Bool { car.platform == "1" }

    var body: some View {
        VStack(spacing: 14) {
            SheetInfoBanner(
                icon: "speaker.wave.3.fill",
                tone: .accent,
                title: isDTSP ? "闪灯并鸣笛" : "闪灯或鸣笛寻车",
                detail: isDTSP ? "请留意周围行人。" : "夜间建议只闪灯。"
            )
            HStack(spacing: 10) {
                if !isDTSP {
                    PanelActionButton(title: "仅闪灯", icon: "lightbulb.fill", tone: .neutral, loading: sending) {
                        Task { await run(1, "闪灯寻车") }
                    }
                    PanelActionButton(title: "仅鸣笛", icon: "speaker.wave.2.fill", tone: .neutral, loading: sending, confirm: "确认鸣笛寻车？") {
                        Task { await run(2, "鸣笛寻车") }
                    }
                }
                PanelActionButton(title: "闪灯鸣笛", icon: "megaphone.fill", tone: .accent, loading: sending, confirm: "确认闪灯并鸣笛？") {
                    Task { await run(3, "闪灯鸣笛") }
                }
            }
            OutcomeBanner(outcome: outcome)
        }
    }

    private func run(_ mode: Int, _ label: String) async {
        sending = true; outcome = nil
        let params: [String: JSON] = ["controlType": .number(Double(mode))]
        do {
            _ = try ControlCatalog.validatedParameters(action: "find_car", parameters: params, platform: car.platform)
            outcome = await service.sendControl(
                action: "find_car",
                label: label,
                params: params,
                car: car)
        } catch let err as CheryError {
            outcome = CommandOutcome(succeeded: false, message: CarService.message(for: err))
        } catch {
            outcome = CommandOutcome(succeeded: false, message: error.localizedDescription)
        }
        sending = false
    }
}

// MARK: - 5. 远程启动 / 熄火

private struct EnginePanel: View {
    let car: Car
    @Binding var sending: Bool
    @Binding var outcome: CommandOutcome?
    @EnvironmentObject private var service: CarService

    @State private var minutes = 15
    private var isSTSP: Bool { car.platform == "2" }
    private var isDTSP: Bool { car.platform == "1" }

    var body: some View {
        VStack(spacing: 14) {
            SheetInfoBanner(
                icon: "bolt.car.fill",
                tone: service.snapshot(for: car)?.engineOn == true ? .warn : .neutral,
                title: "当前动力状态：\(service.snapshot(for: car)?.engineText ?? "未知")",
                detail: isSTSP ? "请在通风处启动，运行时长由车辆决定。" : "请确认车辆停在通风处。"
            )

            if !isSTSP && !isDTSP {
                HStack {
                    Label("启动时长", systemImage: "timer")
                        .font(.system(size: 14, weight: .medium))
                    Spacer()
                    Text("\(minutes) 分钟")
                        .font(Theme.numeric(20, .bold))
                        .foregroundStyle(Theme.accent)
                    Stepper("", value: $minutes, in: 5...30, step: 5)
                        .labelsHidden()
                        .fixedSize()
                }
                .card(padding: 14, radius: 16)
            }

            HStack(spacing: 12) {
                PanelActionButton(
                    title: "远程启动",
                    icon: "power",
                    tone: .accent,
                    loading: sending,
                    confirm: isSTSP ? "确认远程启动车辆？" : "确认远程启动发动机 \(minutes) 分钟？",
                    requireAuth: true
                ) {
                    Task {
                        sending = true; outcome = nil
                        outcome = await service.startEngine(car, minutes: minutes)
                        sending = false
                    }
                }
                PanelActionButton(
                    title: "远程熄火",
                    icon: "stop.circle.fill",
                    tone: .bad,
                    loading: sending,
                    confirm: "确认立即远程熄火？",
                    requireAuth: true
                ) {
                    Task {
                        sending = true; outcome = nil
                        outcome = await service.stopEngine(car)
                        sending = false
                    }
                }
            }

            OutcomeBanner(outcome: outcome)
        }
    }
}

// MARK: - 6. 尾门与前备箱

private struct TailgatePanel: View {
    let car: Car
    @Binding var sending: Bool
    @Binding var outcome: CommandOutcome?
    @EnvironmentObject private var service: CarService

    var body: some View {
        VStack(spacing: 14) {
            SheetInfoBanner(
                icon: "car.side.rear.open",
                tone: .neutral,
                title: car.platform == "0" ? "尾门与前备箱" : "电动尾门",
                detail: "仅配备电动尾门的车型支持远程开闭；操作前请确认周围无人且上方无障碍物。"
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("电动尾门")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    PanelActionButton(
                        title: "打开尾门",
                        icon: "car.side.rear.open",
                        tone: .accent,
                        loading: sending,
                        confirm: "确认打开电动尾门？",
                        requireAuth: true
                    ) {
                        Task { await run(action: "tailgate", label: "打开尾门", params: ["controlType": .string("1")]) }
                    }
                    PanelActionButton(title: "关闭尾门", icon: "car.side", tone: .neutral, loading: sending) {
                        Task { await run(action: "tailgate", label: "关闭尾门", params: ["controlType": .string("0")]) }
                    }
                }
            }

            if car.platform == "0" {
                VStack(alignment: .leading, spacing: 8) {
                    Text("前备箱")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        PanelActionButton(
                            title: "打开前备箱",
                            icon: "car.side.front.open",
                            tone: .warn,
                            loading: sending,
                            confirm: "确认打开前备箱？",
                            requireAuth: true
                        ) {
                            Task { await run(action: "frunk_control", label: "打开前备箱", params: ["controlType": .number(1)]) }
                        }
                        PanelActionButton(title: "关闭前备箱", icon: "car.side", tone: .neutral, loading: sending) {
                            Task { await run(action: "frunk_control", label: "关闭前备箱", params: ["controlType": .number(0)]) }
                        }
                    }
                }
            }

            OutcomeBanner(outcome: outcome)
        }
    }

    private func run(action: String, label: String, params: [String: JSON]) async {
        sending = true; outcome = nil
        do {
            _ = try ControlCatalog.validatedParameters(action: action, parameters: params, platform: car.platform)
            outcome = await service.sendControl(action: action, label: label, params: params, car: car)
        } catch let err as CheryError {
            outcome = CommandOutcome(succeeded: false, message: CarService.message(for: err))
        } catch {
            outcome = CommandOutcome(succeeded: false, message: error.localizedDescription)
        }
        sending = false
    }
}

// MARK: - 7. 座椅加热 / 通风专属面板

private struct SeatPanel: View {
    let car: Car
    @Binding var sending: Bool
    @Binding var outcome: CommandOutcome?
    @EnvironmentObject private var service: CarService

    private enum Mode: String, CaseIterable, Identifiable {
        case heating = "座椅加热"
        case ventilation = "座椅通风"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .heating
    @State private var driverLevel = 2
    @State private var passengerLevel = 0
    @State private var rearLeftLevel = 0
    @State private var rearRightLevel = 0
    @State private var minutes = 15

    private var isSTSP: Bool { car.platform == "2" }
    private var isDTSP: Bool { car.platform == "1" }
    private var supportsRear: Bool { !(isSTSP && mode == .ventilation) }
    private var effectiveAirType: String {
        let raw = car.raw["airType"].text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int(raw) { return String(n) }
        return isDTSP ? "1" : "0"
    }

    var body: some View {
        VStack(spacing: 14) {
            Picker("座椅模式", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            SheetInfoBanner(
                icon: mode == .heating ? "flame.fill" : "snowflake",
                tone: mode == .heating ? .warn : .accent,
                title: mode == .heating ? "座椅加热" : "座椅通风",
                detail: isSTSP
                    ? "通风仅支持前排。"
                    : (isDTSP ? "随空调通道同步下发，需车辆熄火且钥匙在车外。" : "座椅和空调可单独控制。")
            )

            VStack(spacing: 12) {
                seatRow("主驾座椅", level: $driverLevel)
                Divider()
                seatRow("副驾座椅", level: $passengerLevel)
                if supportsRear {
                    Divider()
                    seatRow("后排左侧", level: $rearLeftLevel)
                    Divider()
                    seatRow("后排右侧", level: $rearRightLevel)
                }
                if !isSTSP {
                    Divider()
                    HStack {
                        Label("运行时长", systemImage: "timer")
                            .font(.system(size: 14, weight: .medium))
                        Spacer()
                        Text("\(minutes) 分钟")
                            .font(Theme.numeric(16, .semibold))
                        Stepper("", value: $minutes, in: 5...60, step: 5)
                            .labelsHidden()
                            .fixedSize()
                    }
                }
            }
            .card(padding: 14, radius: 16)

            HStack(spacing: 12) {
                PanelActionButton(
                    title: "应用\(mode == .heating ? "加热" : "通风")设置",
                    icon: mode == .heating ? "flame.fill" : "wind",
                    tone: mode == .heating ? .warn : .accent,
                    loading: sending
                ) {
                    Task { await applySeat(turnAllOff: false) }
                }
                PanelActionButton(
                    title: "全部关闭",
                    icon: "power",
                    tone: .neutral,
                    loading: sending
                ) {
                    Task { await applySeat(turnAllOff: true) }
                }
            }

            OutcomeBanner(outcome: outcome)
        }
    }

    private func seatRow(_ title: String, level: Binding<Int>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 14, weight: .medium))
            Spacer()
            HStack(spacing: 6) {
                ForEach(0...3, id: \.self) { g in
                    Button {
                        Haptics.tap()
                        level.wrappedValue = g
                    } label: {
                        let isSelected = level.wrappedValue == g
                        let activeColor = Theme.tint(mode == .heating ? .warn : .accent)
                        Text(g == 0 ? "关" : "\(g)档")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 40, height: 30)
                            .foregroundStyle(
                                isSelected
                                    ? (g == 0 ? Color.primary : Color.white)
                                    : Color.secondary
                            )
                            .background(
                                isSelected
                                    ? (g == 0 ? Theme.tint(.neutral).opacity(0.24) : activeColor)
                                    : Theme.elevatedSurface,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isSelected && g == 0 ? Theme.tint(.neutral).opacity(0.45) : .clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func applySeat(turnAllOff: Bool) async {
        sending = true; outcome = nil
        let d = turnAllOff ? 0 : driverLevel
        let p = turnAllOff ? 0 : passengerLevel
        let rl = turnAllOff ? 0 : rearLeftLevel
        let rr = turnAllOff ? 0 : rearRightLevel
        let label = turnAllOff ? "关闭\(mode.rawValue)" : mode.rawValue

        var params: [String: JSON] = [:]
        let action: String
        if isDTSP {
            // DTSP 的座椅加热/通风复用 /airState 接口，服务端要求附带 airType、airState、airTemperature、airTime，
            // 否则返回 401「请求参数格式不正确」。且仅发送实际选中的座位，避免未配后排加热的轿车触发参数校验失败。
            action = "air"
            let anySeatOn = d > 0 || p > 0 || rl > 0 || rr > 0
            let acCurrentlyOn = service.snapshot(for: car)?.acOn == true
            params["airType"] = .string(effectiveAirType)
            params["airControlType"] = .string((anySeatOn || acCurrentlyOn) ? "1" : "0")
            params["temperature"] = .string("22.0")
            params["times"] = .string(String(minutes))

            let (mKey, pKey, blKey, brKey) = mode == .heating
                ? ("mSeatHeating", "pSeatHeating", "blSeatHeating", "brSeatHeating")
                : ("mSeatAiry", "pSeatAiry", "blSeatAiry", "brSeatAiry")
            if turnAllOff || !anySeatOn {
                params[mKey] = .string("0")
                params[pKey] = .string("0")
                if rearLeftLevel > 0 { params[blKey] = .string("0") }
                if rearRightLevel > 0 { params[brKey] = .string("0") }
            } else {
                if d > 0 { params[mKey] = .string(String(d)) }
                if p > 0 { params[pKey] = .string(String(p)) }
                if rl > 0 { params[blKey] = .string(String(rl)) }
                if rr > 0 { params[brKey] = .string(String(rr)) }
            }
        } else {
            action = "seat"
            if mode == .heating {
                params["mSeatHeating"] = .string(String(d))
                params["pSeatHeating"] = .string(String(p))
                if supportsRear {
                    params["blSeatHeating"] = .string(String(rl))
                    params["brSeatHeating"] = .string(String(rr))
                    if turnAllOff && isSTSP {
                        params["bmSeatHeating"] = .string("0")
                    }
                }
            } else {
                params["mSeatAiry"] = .string(String(d))
                params["pSeatAiry"] = .string(String(p))
                if supportsRear {
                    params["blSeatAiry"] = .string(String(rl))
                    params["brSeatAiry"] = .string(String(rr))
                }
            }
            if !isSTSP {
                params["times"] = .number(Double(minutes))
            }
        }

        do {
            _ = try ControlCatalog.validatedParameters(action: action, parameters: params, platform: car.platform)
            let result = await service.sendControl(action: action, label: label, params: params, car: car)
            outcome = result
            if turnAllOff && result.succeeded {
                driverLevel = 0
                passengerLevel = 0
                rearLeftLevel = 0
                rearRightLevel = 0
            }
        } catch let err as CheryError {
            outcome = CommandOutcome(succeeded: false, message: CarService.message(for: err))
        } catch {
            outcome = CommandOutcome(succeeded: false, message: error.localizedDescription)
        }
        sending = false
    }
}

// MARK: - 8. 天窗与方向盘加热

private struct SunroofSteeringPanel: View {
    let car: Car
    @Binding var sending: Bool
    @Binding var outcome: CommandOutcome?
    @EnvironmentObject private var service: CarService

    @State private var panoramic = false
    @State private var steeringLevel = 2

    private var isSTSP: Bool { car.platform == "2" }
    private var isDTSP: Bool { car.platform == "1" }

    var body: some View {
        VStack(spacing: 14) {
            if isDTSP {
                SheetInfoBanner(
                    icon: "exclamationmark.triangle.fill",
                    tone: .warn,
                    title: "此车暂不支持远程操作",
                    detail: "请在车内控制天窗和方向盘加热。"
                )
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("天窗控制", systemImage: "sun.max.fill")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        if !isSTSP {
                            Toggle("全景模式", isOn: $panoramic)
                                .labelsHidden()
                                .tint(Theme.accent)
                            Text(panoramic ? "全景" : "普通")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 10) {
                        PanelActionButton(title: "关闭天窗", icon: "rectangle.fill", tone: .accent, loading: sending) {
                            Task { await sendSunroof("0", "关闭天窗") }
                        }
                        PanelActionButton(title: "翘起通风", icon: "wind", tone: .ok, loading: sending, confirm: "确认翘起天窗通风？", requireAuth: true) {
                            Task { await sendSunroof("2", "天窗通风") }
                        }
                        PanelActionButton(
                            title: "打开天窗",
                            icon: "sun.max.fill",
                            tone: .warn,
                            loading: sending,
                            confirm: "确认打开天窗？",
                            requireAuth: true
                        ) {
                            Task { await sendSunroof("1", "打开天窗") }
                        }
                    }
                }
                .card(padding: 14, radius: 16)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("方向盘加热", systemImage: "steeringwheel.and.heat.waves")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text("\(steeringLevel) 档")
                            .font(Theme.numeric(15, .bold))
                            .foregroundStyle(Theme.tint(.warn))
                        Stepper("", value: $steeringLevel, in: 1...3, step: 1)
                            .labelsHidden()
                            .fixedSize()
                    }
                    HStack(spacing: 12) {
                        PanelActionButton(title: "开启加热", icon: "flame.fill", tone: .warn, loading: sending) {
                            Task {
                                await sendGeneric(
                                    action: "steering_wheel_control",
                                    label: "方向盘加热",
                                    params: ["controlType": .string("1"), "level": .number(Double(steeringLevel))]
                                )
                            }
                        }
                        PanelActionButton(title: "关闭加热", icon: "power", tone: .neutral, loading: sending) {
                            Task {
                                await sendGeneric(
                                    action: "steering_wheel_control",
                                    label: "关闭方向盘加热",
                                    params: ["controlType": .string("0"), "level": .number(0)]
                                )
                            }
                        }
                    }
                }
                .card(padding: 14, radius: 16)
            }

            OutcomeBanner(outcome: outcome)
        }
    }

    private func sendSunroof(_ controlType: String, _ label: String) async {
        let skylightType = isSTSP ? "0" : (panoramic ? "1" : "0")
        await sendGeneric(
            action: "sunroof",
            label: label,
            params: ["controlType": .string(controlType), "skylightType": .string(skylightType)]
        )
    }

    private func sendGeneric(action: String, label: String, params: [String: JSON]) async {
        sending = true; outcome = nil
        do {
            _ = try ControlCatalog.validatedParameters(action: action, parameters: params, platform: car.platform)
            outcome = await service.sendControl(action: action, label: label, params: params, car: car)
        } catch let err as CheryError {
            outcome = CommandOutcome(succeeded: false, message: CarService.message(for: err))
        } catch {
            outcome = CommandOutcome(succeeded: false, message: error.localizedDescription)
        }
        sending = false
    }
}

// MARK: - 9. 充电启停（新能源 / 混动车型）

private struct ChargeControlPanel: View {
    let car: Car
    @Binding var sending: Bool
    @Binding var outcome: CommandOutcome?
    @EnvironmentObject private var service: CarService

    private var supported: Bool { car.platform == "0" || car.platform == "2" }

    var body: some View {
        VStack(spacing: 14) {
            SheetInfoBanner(
                icon: "bolt.batteryblock.fill",
                tone: supported ? .ok : .warn,
                title: supported ? "远程充电" : "此车暂不支持远程充电",
                detail: supported ? "请确认充电枪已连接。" : "请在车内操作。"
            )

            if supported {
                HStack(spacing: 12) {
                    PanelActionButton(title: "开始充电", icon: "bolt.fill", tone: .ok, loading: sending) {
                        Task { await run("1", "开始充电") }
                    }
                    PanelActionButton(
                        title: "停止充电",
                        icon: "bolt.slash.fill",
                        tone: .warn,
                        loading: sending,
                        confirm: "确认停止当前充电？"
                    ) {
                        Task { await run("0", "停止充电") }
                    }
                }
            }

            OutcomeBanner(outcome: outcome)
        }
    }

    private func run(_ mode: String, _ label: String) async {
        sending = true; outcome = nil
        let params: [String: JSON] = ["controlType": .string(mode)]
        do {
            _ = try ControlCatalog.validatedParameters(
                action: "charge_start_stop_control",
                parameters: params,
                platform: car.platform
            )
            outcome = await service.sendControl(
                action: "charge_start_stop_control",
                label: label,
                params: params,
                car: car
            )
        } catch let err as CheryError {
            outcome = CommandOutcome(succeeded: false, message: CarService.message(for: err))
        } catch {
            outcome = CommandOutcome(succeeded: false, message: error.localizedDescription)
        }
        sending = false
    }
}

// MARK: - 通用面板零件

private struct SheetInfoBanner: View {
    let icon: String
    let tone: Theme.Tone
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.tint(tone))
                .frame(width: 28, height: 28)
                .background(Theme.tint(tone).opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardStroke))
    }
}

private struct PanelActionButton: View {
    @EnvironmentObject private var service: CarService
    let title: String
    let icon: String
    var tone: Theme.Tone
    var loading: Bool = false
    var confirm: String?
    /// 危险动作（解锁/开窗/开尾门/开天窗/启动或熄火）：二次确认后再做 Face ID / 指纹 / 锁屏密码验证。
    var requireAuth: Bool = false
    let action: () -> Void

    @State private var confirming = false

    var body: some View {
        if let confirm {
            coreButton { confirming = true }
                .confirmationDialog(confirm, isPresented: $confirming, titleVisibility: .visible) {
                    Button("确认\(title)", role: .destructive) {
                        guard requireAuth, !service.demo else { action(); return }
                        Task { @MainActor in
                            if await UserAuth.verify(reason: "验证身份后执行「\(title)」") {
                                action()
                            }
                        }
                    }
                    Button("取消", role: .cancel) {}
                }
        } else {
            coreButton { action() }
        }
    }

    private func coreButton(_ handle: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            handle()
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.tint(tone).opacity(0.13))
                    if loading {
                        ProgressView().tint(Theme.tint(tone))
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(Theme.tint(tone))
                    }
                }
                .frame(height: 52)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }
}

private struct OutcomeBanner: View {
    let outcome: CommandOutcome?

    var body: some View {
        if let outcome {
            let tone: Theme.Tone = outcome.succeeded ? .ok : .bad
            HStack(spacing: 8) {
                Image(systemName: outcome.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.tint(tone))
                Text(outcome.message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.tint(tone))
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Theme.tint(tone).opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}
