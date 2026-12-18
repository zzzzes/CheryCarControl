import SwiftUI
import MapKit
import CheryVehicleSDK

/// 登录后的主壳：告别传统厚底栏，采用 iOS 原生悬浮毛玻璃三段切换岛（车控 / 车况 / 车库）。
struct MainTabView: View {
    @EnvironmentObject private var service: CarService

    enum Mode: String, CaseIterable, Identifiable {
        case cockpit = "车控"
        case status = "车况"
        case garage = "车库"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .cockpit: return "dial.medium.fill"
            case .status: return "waveform.path.ecg"
            case .garage: return "car.2.fill"
            }
        }
    }

    @State private var mode: Mode = .cockpit
    @State private var selectedVIN: String = ""
    @State private var showWidgetPreview = false
    @Namespace private var dockNS

    private var activeCar: Car? {
        if let matched = service.cars.first(where: { $0.vin == selectedVIN }) {
            return matched
        }
        return service.cars.first
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let car = activeCar {
                    switch mode {
                    case .cockpit:
                        HorizonCockpitView(
                            car: car,
                            onSelectCar: { selectedVIN = $0.vin },
                            onSwitchToStatus: {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                    mode = .status
                                }
                            }
                        )
                    case .status:
                        NavigationStack {
                            VehicleDiagnosticsTabView(car: car)
                        }
                    case .garage:
                        NavigationStack {
                            ProfileTabView(
                                activeVIN: car.vin,
                                onSelectCar: { picked in
                                    selectedVIN = picked.vin
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                        mode = .cockpit
                                    }
                                }
                            )
                        }
                    }
                } else {
                    emptyGaragePlaceholder
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if activeCar != nil {
                floatingGlassDock
                    .padding(.bottom, 6)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .onAppear { syncSelectionFromLaunchOrDeepLink() }
        .onChange(of: service.deepLink) { _ in syncSelectionFromLaunchOrDeepLink() }
        .onChange(of: service.cars) { _ in
            if activeCar == nil, let first = service.cars.first {
                selectedVIN = first.vin
            }
        }
        .sheet(isPresented: $showWidgetPreview) {
            NavigationStack {
                WidgetPreviewView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showWidgetPreview = false }
                        }
                    }
            }
        }
    }

    /// 悬浮毛玻璃三段切换岛（居中悬浮，不遮挡整条底边）。
    private var floatingGlassDock: some View {
        HStack(spacing: 4) {
            ForEach(Mode.allCases) { item in
                let isSelected = mode == item
                Button {
                    Haptics.tap()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.80)) {
                        mode = item
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.system(size: 13, weight: .semibold))
                        Text(item.rawValue)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(isSelected ? .white : .secondary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Theme.accent, Theme.accentSecondary],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .matchedGeometryEffect(id: "dockPill", in: dockNS)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.cardStroke, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.16), radius: 18, x: 0, y: 8)
    }

    private func syncSelectionFromLaunchOrDeepLink() {
        if let linked = service.deepLink {
            selectedVIN = linked.vin
            mode = .cockpit
            service.clearDeepLink()
            return
        }
        let args = CommandLine.arguments
        func argValue(_ flag: String) -> String? {
            guard let idx = args.firstIndex(of: flag), args.indices.contains(idx + 1) else { return nil }
            return args[idx + 1]
        }
        if let carArg = argValue("-car"), let index = Int(carArg),
           service.cars.indices.contains(index - 1) {
            selectedVIN = service.cars[index - 1].vin
        } else if selectedVIN.isEmpty, let first = service.cars.first {
            selectedVIN = first.vin
        }
        if let screen = argValue("-screen") {
            switch screen.lowercased() {
            case "widget": showWidgetPreview = true
            case "vehicle", "tyres", "status": mode = .status
            case "me", "garage": mode = .garage
            default: mode = .cockpit
            }
        }
    }

    private var emptyGaragePlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "car.side")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.secondary)
            Text("当前账号下没有可用车辆").font(.headline)
            Button("重新拉取") { Task { await service.loadCars() } }
                .buttonStyle(GhostButtonStyle())
                .frame(width: 140)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
    }
}

// MARK: - 原创方案 A：Horizon Cockpit 非对称 Bento 精密驾驶舱（一屏零滑动）

struct HorizonCockpitView: View {
    @EnvironmentObject private var service: CarService
    @Environment(\.colorScheme) private var colorScheme
    let car: Car
    let onSelectCar: (Car) -> Void
    let onSwitchToStatus: () -> Void

    private struct SheetRequest: Identifiable {
        let id = UUID()
        let sheet: ControlSheet
        var presetTemp: Double? = nil
        var presetDefrost: Bool = false
    }

    private enum Modal: String, Identifiable {
        case visualPicker, position, catalog, records
        var id: String { rawValue }
    }

    @State private var sheetRequest: SheetRequest?
    @State private var activeModal: Modal?
    @State private var visual: VehicleVisual = .default3D
    @State private var resetStageTrigger = 0

    private var snapshot: CarSnapshot? { service.snapshot(for: car) }
    private var state: JSON { service.state(for: car) }
    private var health: JSON { service.health(for: car) }
    private var tyres: [JSON] { health["tyres"].array ?? [] }
    private var carTickets: [CommandTicket] { service.pendingTickets(for: car) }
    private var busyAction: String? { service.busyAction }
    private var isDark: Bool { colorScheme == .dark }

    /// 随车况实时呼吸的顶部氛围光场色：引擎运行=炽橙 / 空调开=冰蓝 / 未锁=警觉琥珀 / 正常=星海蓝
    private var ambientAuraColor: Color {
        if snapshot?.engineOn == true { return Color(red: 0.96, green: 0.56, blue: 0.16) }
        if snapshot?.acOn == true { return Color(red: 0.20, green: 0.68, blue: 1.00) }
        if snapshot?.locked == false { return Theme.amber }
        return Theme.accent
    }

    var body: some View {
        GeometryReader { geo in
            let stageHeight = min(176, max(142, geo.size.height * 0.235))
            ZStack(alignment: .top) {
                // 顶部动态情绪氛围光场（无缝延伸至状态栏顶部）
                RadialGradient(
                    colors: [
                        ambientAuraColor.opacity(isDark ? 0.24 : 0.13),
                        ambientAuraColor.opacity(isDark ? 0.07 : 0.03),
                        Color.clear,
                    ],
                    center: UnitPoint(x: 0.5, y: 0.14),
                    startRadius: 16,
                    endRadius: 320
                )
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.6), value: ambientAuraColor)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 10) {
                        cockpitHeader
                        VehicleStageView(
                            visual: visual,
                            locked: snapshot?.locked,
                            engineOn: snapshot?.engineOn,
                            acOn: snapshot?.acOn,
                            isDark: isDark,
                            resetTrigger: resetStageTrigger,
                            onCustomize: { activeModal = .visualPicker },
                            onReset: { resetStageTrigger += 1 }
                        )
                        .frame(height: stageHeight)

                        horizonRangeHUD
                        departureScenarioStrip
                        asymmetricBentoGrid
                        mechanicalActionBar
                        microTyreRail
                    }
                    .padding(.horizontal, 15)
                    .padding(.top, 4)
                    .padding(.bottom, 74) // 为底部悬浮毛玻璃岛留出精准空间
                    .frame(minHeight: geo.size.height, alignment: .top)
                }
                .refreshable { await service.refreshAll(for: car) }
            }
        }
        .onAppear { visual = VehicleVisualStore.load(for: car.vin) }
        .onChange(of: car.vin) { newVIN in
            visual = VehicleVisualStore.load(for: newVIN)
            Task { await service.refreshAll(for: car) }
        }
        .task {
            await service.refreshAll(for: car)
            await handleOpenArg()
        }
        .sheet(item: $sheetRequest) { req in
            ControlSheetHost(
                car: car,
                sheet: req.sheet,
                presetTemp: req.presetTemp,
                presetDefrost: req.presetDefrost
            )
        }
        .sheet(item: $activeModal) { modal in
            switch modal {
            case .visualPicker:
                VehicleVisualPickerSheet(car: car, visual: $visual)
            case .position:
                NavigationStack {
                    QuickPositionModal(car: car, coordinate: coordinate)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { activeModal = nil }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            case .catalog:
                NavigationStack { ControlCatalogView(car: car) }
            case .records:
                NavigationStack { RecordsView(filterVIN: car.vin) }
            }
        }
    }

    private func handleOpenArg() async {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "-open"), args.indices.contains(idx + 1) else { return }
        let target = args[idx + 1].lowercased()
        try? await Task.sleep(for: .milliseconds(350))
        if let sheet = ControlSheet(launchName: target) {
            sheetRequest = SheetRequest(sheet: sheet)
        } else if target == "visual" || target == "car" {
            activeModal = .visualPicker
        }
    }

    // MARK: - 1. 极简驾驶舱顶栏

    private var cockpitHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(car.name)
                        .font(.system(size: 21, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    if service.cars.count > 1 {
                        Menu {
                            ForEach(service.cars) { item in
                                Button {
                                    Haptics.tap()
                                    onSelectCar(item)
                                } label: {
                                    HStack {
                                        Text("\(item.name) · \(item.platformName)")
                                        if item.vin == car.vin { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 22, height: 22)
                                .background(Theme.elevatedSurface, in: Circle())
                        }
                    }
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(snapshot == nil ? Theme.tint(.neutral) : Theme.tint(.ok))
                        .frame(width: 6, height: 6)
                    Text("\(car.maskedPlate) · \(snapshot?.updatedLabel ?? "尚未同步")")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                headerIconButton(
                    icon: "arrow.clockwise",
                    loading: busyAction == "刷新车况" || busyAction == "读取权限"
                ) {
                    Task { await service.refreshAll(for: car) }
                }
                headerIconButton(icon: "camera.viewfinder", loading: false) {
                    activeModal = .visualPicker
                }
                headerIconButton(icon: "clock.arrow.circlepath", loading: false, badge: !carTickets.isEmpty) {
                    activeModal = .records
                }
            }
        }
    }

    private func headerIconButton(
        icon: String,
        loading: Bool,
        badge: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    Circle().fill(Theme.card.opacity(isDark ? 0.85 : 0.92))
                    if loading {
                        ProgressView().scaleEffect(0.65)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                }
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(Theme.cardStroke, lineWidth: 1))

                if badge {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 7, height: 7)
                        .offset(x: -1, y: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    // MARK: - 2. Horizon HUD 精密能量标尺（原创组件）

    private var horizonRangeHUD: some View {
        HStack(spacing: 14) {
            // 左侧：精密续航读数 + 总里程
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(snapshot?.rangeText ?? "—")
                        .font(Theme.numeric(28, .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("km")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Text("综合续航 · \(formattedOdometer) km")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 122, alignment: .leading)

            // 右侧：5 段精密刻度油电双标尺
            VStack(spacing: 7) {
                segmentedGaugeRow(
                    icon: "bolt.fill",
                    label: snapshot?.electricRangeText.map { "电 \($0)km" } ?? "电量",
                    valueText: snapshot?.batteryText ?? "—",
                    percent: snapshot?.batteryPercent,
                    color: Theme.tint(.ok)
                )
                segmentedGaugeRow(
                    icon: "fuelpump.fill",
                    label: "燃油",
                    valueText: snapshot?.fuelText ?? "—",
                    percent: snapshot?.fuelPercent,
                    color: Theme.amber
                )
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        )
    }

    private func segmentedGaugeRow(
        icon: String,
        label: String,
        valueText: String,
        percent: Double?,
        color: Color
    ) -> some View {
        let ratio = max(0, min(1, (percent ?? 0) / 100))
        return HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 11)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 54, alignment: .leading)
                .lineLimit(1)

            // 5 段精密机械仪表刻度条
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { seg in
                    let segLow = Double(seg) * 0.2
                    let segFill = max(0, min(1, (ratio - segLow) / 0.2))
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.tint(.neutral).opacity(0.14))
                            if segFill > 0 {
                                Capsule()
                                    .fill(color)
                                    .frame(width: g.size.width * segFill)
                            }
                        }
                    }
                    .frame(height: 5)
                }
            }

            Text(valueText)
                .font(Theme.numeric(11.5, .bold))
                .frame(width: 34, alignment: .trailing)
        }
    }

    private var formattedOdometer: String {
        guard let km = snapshot?.odometerKm else { return "—" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: km)) ?? CarSnapshot.trim(km)
    }

    // MARK: - 3. 「出发备车」一键场景胶囊条

    private var departureScenarioStrip: some View {
        HStack(spacing: 7) {
            scenarioChip(icon: "snowflake", title: "凉爽 18°", tint: Color(red: 0.20, green: 0.65, blue: 0.98)) {
                sheetRequest = SheetRequest(sheet: .climate, presetTemp: 18, presetDefrost: false)
            }
            scenarioChip(icon: "flame.fill", title: "暖车 28°", tint: Theme.amber) {
                sheetRequest = SheetRequest(sheet: .climate, presetTemp: 28, presetDefrost: true)
            }
            scenarioChip(icon: "location.fill", title: "车位导航", tint: Theme.accent) {
                activeModal = .position
            }
            scenarioChip(icon: "slider.horizontal.3", title: "全部控制", tint: Theme.tint(.neutral)) {
                activeModal = .catalog
            }
        }
    }

    private func scenarioChip(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7.5)
            .padding(.horizontal, 6)
            .background(Theme.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.cardStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 4. 非对称黄金比例 Bento 主控区（左大主卡 + 右双卡）

    private var asymmetricBentoGrid: some View {
        HStack(spacing: 10) {
            // 左侧大主卡（黄金比例 ~41% 宽）：门锁与安全主控
            lockHeroBentoCard
                .frame(width: 146)

            // 右侧上下双卡（~59% 宽）：座舱气候 & 远程动力
            VStack(spacing: 10) {
                rightBentoTile(
                    icon: "wind",
                    title: "座舱气候",
                    subtitle: snapshot?.acOn == true ? "空调运行中" : (snapshot?.acOn == false ? "已关闭 · 16–32°" : "温控 / 除霜"),
                    badge: snapshot?.acOn == true ? "ON" : "OFF",
                    active: snapshot?.acOn == true,
                    activeColor: Color(red: 0.18, green: 0.62, blue: 1.0),
                    loading: busyAction?.contains("空调") == true || busyAction?.contains("除霜") == true
                ) {
                    sheetRequest = SheetRequest(sheet: .climate)
                }

                rightBentoTile(
                    icon: "power",
                    title: "远程动力",
                    subtitle: snapshot?.engineOn == true ? "发动机运行中" : "远程启动 / 熄火",
                    badge: snapshot?.engineOn == true ? "RUN" : "IDLE",
                    active: snapshot?.engineOn == true,
                    activeColor: Theme.amber,
                    loading: busyAction == "启动发动机" || busyAction == "熄火"
                ) {
                    sheetRequest = SheetRequest(sheet: .engine)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: 150)
    }

    private var lockHeroBentoCard: some View {
        let unlocked = snapshot?.locked == false
        let loading = busyAction == "锁车" || busyAction == "解锁"
        return Button {
            Haptics.tap()
            sheetRequest = SheetRequest(sheet: .lock)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Circle()
                        .fill(unlocked ? Color.white : Color(red: 0.45, green: 0.96, blue: 0.72))
                        .frame(width: 7, height: 7)
                    Spacer()
                    Text(car.platformName)
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.14), in: Capsule())
                }

                Spacer()

                ZStack {
                    Circle()
                        .fill(.white.opacity(0.16))
                        .frame(width: 46, height: 46)
                    if loading {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: unlocked ? "lock.open.fill" : "lock.fill")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }

                Spacer()

                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot?.lockText ?? "门锁未知")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Text("轻点锁车 / 解锁")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: unlocked
                        ? [Color(red: 0.92, green: 0.48, blue: 0.12), Color(red: 0.76, green: 0.30, blue: 0.08)]
                        : (isDark
                           ? [Color(red: 0.16, green: 0.28, blue: 0.62), Color(red: 0.10, green: 0.16, blue: 0.34)]
                           : [Color(red: 0.16, green: 0.32, blue: 0.84), Color(red: 0.10, green: 0.20, blue: 0.58)]),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .shadow(
                color: (unlocked ? Theme.amber : Theme.accent).opacity(isDark ? 0.25 : 0.20),
                radius: 14, x: 0, y: 6
            )
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    private func rightBentoTile(
        icon: String,
        title: String,
        subtitle: String,
        badge: String,
        active: Bool,
        activeColor: Color,
        loading: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(active ? activeColor : Theme.elevatedSurface)
                    if loading {
                        ProgressView().scaleEffect(0.7).tint(active ? .white : Theme.accent)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(active ? .white : .primary)
                    }
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(badge)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(active ? activeColor : .secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                active ? activeColor.opacity(0.16) : Theme.elevatedSurface,
                                in: Capsule()
                            )
                    }
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(active ? activeColor : .secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.card)
                    .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 4)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(active ? activeColor.opacity(0.45) : Theme.cardStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    // MARK: - 5. 一行 5 枚精密机械触控键

    private var mechanicalActionBar: some View {
        HStack(spacing: 8) {
            mechKey(icon: "speaker.wave.2.fill", title: "寻车", loading: busyAction?.contains("寻车") == true || busyAction == "闪灯鸣笛") {
                sheetRequest = SheetRequest(sheet: .findCar)
            }
            mechKey(icon: "rectangle.split.3x1", title: "车窗", loading: busyAction?.contains("窗") == true) {
                sheetRequest = SheetRequest(sheet: .window)
            }
            mechKey(icon: "car.side.rear.open", title: "尾门", loading: busyAction?.contains("尾门") == true || busyAction?.contains("前备箱") == true) {
                sheetRequest = SheetRequest(sheet: .tailgate)
            }
            mechKey(icon: "carseat.left.fill", title: "座椅", loading: busyAction?.contains("座椅") == true) {
                sheetRequest = SheetRequest(sheet: .seat)
            }
            mechKey(icon: "sun.max.fill", title: "天窗", loading: busyAction?.contains("天窗") == true || busyAction?.contains("方向盘") == true) {
                sheetRequest = SheetRequest(sheet: .sunroof)
            }
        }
    }

    private func mechKey(icon: String, title: String, loading: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 5) {
                if loading {
                    ProgressView().scaleEffect(0.7).frame(height: 20)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(height: 20)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.card)
                    .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 3)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.cardStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    // MARK: - 6. 超紧凑一行四轮胎压诊断微条

    private var tyreWarningTone: Theme.Tone {
        switch health["tyre_warning"].boolValue {
        case .some(true): return .bad
        case .some(false): return .ok
        case .none: return .neutral
        }
    }

    private var microTyreRail: some View {
        Button {
            Haptics.tap()
            onSwitchToStatus()
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Theme.tint(tyreWarningTone))
                        .frame(width: 6.5, height: 6.5)
                    Text("胎压")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                if tyres.count == 4 {
                    HStack(spacing: 6) {
                        tyreMiniTag("左前", tyres[0])
                        tyreMiniTag("右前", tyres[1])
                        tyreMiniTag("左后", tyres[2])
                        tyreMiniTag("右后", tyres[3])
                    }
                } else {
                    Text("点击查看诊断与胎温")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                    Spacer()
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.cardStroke))
        }
        .buttonStyle(.plain)
    }

    private func tyreMiniTag(_ label: String, _ entry: JSON) -> some View {
        var pressure: Double?
        if case .number(let n) = entry["pressure_kpa"] { pressure = n }
        let isWarn = entry["status"].text == "warning"
        return HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(isWarn ? Theme.tint(.bad) : Theme.tint(.neutral))
            Text(CarSnapshot.format(kpa: pressure))
                .font(Theme.numeric(12, .bold))
                .foregroundStyle(isWarn ? Theme.tint(.bad) : .primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(
            isWarn ? Theme.tint(.bad).opacity(0.12) : Theme.elevatedSurface,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private var coordinate: (lat: Double, lon: Double)? {
        func number(_ key: String) -> Double? {
            switch state[key] {
            case .string(let text): return Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
            case .number(let value): return value.isFinite ? value : nil
            default: return nil
            }
        }
        guard let lat = number("lat"), let lon = number("lon"),
              (-90...90).contains(lat), (-180...180).contains(lon),
              !(lat == 0 && lon == 0) else { return nil }
        return (lat, lon)
    }
}

// MARK: - 快捷位置弹窗

private struct QuickPositionModal: View {
    let car: Car
    let coordinate: (lat: Double, lon: Double)?

    private struct MapPin: Identifiable {
        let id = UUID()
        let coordinate: CLLocationCoordinate2D
    }

    var body: some View {
        VStack(spacing: 14) {
            if let c = coordinate {
                Map(
                    coordinateRegion: .constant(MKCoordinateRegion(
                        center: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon),
                        span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004))),
                    interactionModes: [.zoom, .pan],
                    annotationItems: [MapPin(coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon))]
                ) { pin in
                    MapMarker(coordinate: pin.coordinate, tint: Theme.accent)
                }
                .frame(maxWidth: .infinity, minHeight: 240, maxHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                Text(String(format: "车辆上报坐标：%.5f, %.5f", c.lat, c.lon))
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    Haptics.tap()
                    let coord = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)
                    let item = MKMapItem(placemark: MKPlacemark(coordinate: coord))
                    item.name = car.name
                    item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                } label: {
                    Label("在 Apple 地图中导航前往", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
            } else {
                Text("当前车况没有经纬度。部分平台仅在特定状态或寻车后上报位置。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 40)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("车辆位置")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 车况诊断页（胎压胎温、地图定位、远程能力、全协议目录）

struct VehicleDiagnosticsTabView: View {
    @EnvironmentObject private var service: CarService
    let car: Car
    @State private var showCatalog = false

    private var state: JSON { service.state(for: car) }
    private var health: JSON { service.health(for: car) }
    private var permissions: JSON { service.permissions(for: car) }
    private var features: JSON { service.features(for: car) }

    private var coordinate: (lat: Double, lon: Double)? {
        func number(_ key: String) -> Double? {
            switch state[key] {
            case .string(let text): return Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
            case .number(let value): return value.isFinite ? value : nil
            default: return nil
            }
        }
        guard let lat = number("lat"), let lon = number("lon"),
              (-90...90).contains(lat), (-180...180).contains(lon),
              !(lat == 0 && lon == 0) else { return nil }
        return (lat, lon)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                TyreCard(health: health)
                positionCard
                CapabilityCard(car: car, features: features, permissions: permissions)
                catalogEntryCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 84)
        }
        .refreshable { await service.refreshAll(for: car) }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("车况诊断")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showCatalog) {
            NavigationStack { ControlCatalogView(car: car) }
        }
    }

    private struct MapPin: Identifiable {
        let id = UUID()
        let coordinate: CLLocationCoordinate2D
    }

    private var positionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "车辆位置", icon: "location.fill")
                if let c = coordinate {
                    Button {
                        Haptics.tap()
                        let coord = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)
                        let item = MKMapItem(placemark: MKPlacemark(coordinate: coord))
                        item.name = car.name
                        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                    } label: {
                        Label("导航", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let c = coordinate {
                Map(
                    coordinateRegion: .constant(MKCoordinateRegion(
                        center: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon),
                        span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005))),
                    interactionModes: [.zoom, .pan],
                    annotationItems: [MapPin(coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon))]
                ) { pin in
                    MapMarker(coordinate: pin.coordinate, tint: Theme.accent)
                }
                .frame(height: 156)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text(String(format: "车辆上报坐标：%.5f, %.5f", c.lat, c.lon))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else {
                Text("当前车况没有经纬度。部分平台仅在特定状态或寻车后上报位置。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var catalogEntryCard: some View {
        Button {
            Haptics.tap()
            showCatalog = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 38, height: 38)
                    .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("全部 \(ControlCatalog.definitions.count) 个协议控制动作")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("支持标量与嵌套 JSON 编辑及离线校验")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .card(padding: 14)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 车库与设置页

struct ProfileTabView: View {
    @EnvironmentObject private var service: CarService
    let activeVIN: String
    let onSelectCar: (Car) -> Void

    @State private var showRecords = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if service.demo {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.amber)
                        Text("当前为离线演示模式 · 操作本地联动，不联网")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .card(padding: 12, radius: 14)
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "我的车库", icon: "car.2.fill", trailing: "\(service.cars.count) 辆")
                    ForEach(service.cars) { car in
                        Button {
                            Haptics.tap()
                            onSelectCar(car)
                        } label: {
                            GarageCarCard(
                                car: car,
                                snapshot: service.snapshot(for: car),
                                pendingCount: service.pendingTickets(for: car).count
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                                    .strokeBorder(car.vin == activeVIN ? Theme.accent : .clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(spacing: 0) {
                    NavigationLink {
                        WidgetPreviewView()
                    } label: {
                        menuRow(icon: "square.grid.2x2", title: "桌面小组件预览", detail: "支持多车切换")
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 46)

                    Button {
                        showRecords = true
                    } label: {
                        menuRow(icon: "clock.arrow.circlepath", title: "全部指令记录", detail: "\(service.pending.count) 条")
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 46)

                    Button {
                        Task { await service.refreshAll() }
                    } label: {
                        menuRow(icon: "arrow.clockwise", title: "刷新全部车辆快照", detail: "同步至桌面小组件")
                    }
                    .buttonStyle(.plain)
                }
                .card(padding: 6, radius: 18)

                Button(role: .destructive) {
                    service.logout()
                } label: {
                    Text(service.demo ? "退出演示模式" : "退出登录并清除本机会话")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.tint(.bad))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardStroke))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 84)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("车库")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showRecords) {
            NavigationStack { RecordsView() }
        }
    }

    private func menuRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(.primary)
            Spacer()
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

// MARK: - 指令记录列表

struct RecordsView: View {
    var filterVIN: String? = nil
    @EnvironmentObject private var service: CarService
    @Environment(\.dismiss) private var dismiss

    private var tickets: [CommandTicket] {
        let base = filterVIN.map { vin in service.pending.filter { $0.vin == vin } } ?? service.pending
        return base.reversed()
    }

    var body: some View {
        List {
            if tickets.isEmpty {
                Text("还没有下发过指令").foregroundStyle(.secondary)
            }
            ForEach(tickets, id: \.identityKey) { ticket in
                PendingTicketRow(ticket: ticket, receipt: service.receipts[ticket.identityKey])
            }
        }
        .navigationTitle("指令记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        }
    }
}
