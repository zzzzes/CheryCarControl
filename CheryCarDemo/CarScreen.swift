import SwiftUI
import CoreLocation
import MapKit
import CheryVehicleSDK

/// 登录后的主壳：悬浮毛玻璃三段切换岛，命名与功能严格对应 —— 首页 / 车辆 / 我的。
struct MainTabView: View {
    @EnvironmentObject private var service: CarService
    var stageReady: Bool = true

    enum Mode: String, CaseIterable, Identifiable {
        case home = "首页"
        case vehicle = "车辆"
        case me = "我的"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .home: return "house.fill"
            case .vehicle: return "car.fill"
            case .me: return "person.fill"
            }
        }
    }

    @State private var mode: Mode = .home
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
        ZStack {
            Group {
                if let car = activeCar {
                    ZStack {
                        // 首页常驻内存不销毁：切换「车辆 / 我的」再回首页 0ms 秒显，绝不重新加载 3D 车模。
                        HorizonCockpitView(
                            car: car,
                            stageReady: stageReady,
                            onSelectCar: { selectedVIN = $0.vin }
                        )
                        .opacity(mode == .home ? 1 : 0)
                        .allowsHitTesting(mode == .home)

                        if mode == .vehicle {
                            VehicleTabView(car: car)
                                .background(Theme.background.ignoresSafeArea())
                        } else if mode == .me {
                            ProfileTabView(
                                activeCar: car,
                                onSelectCar: { picked in
                                    selectedVIN = picked.vin
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                        mode = .home
                                    }
                                }
                            )
                            .background(Theme.background.ignoresSafeArea())
                        }
                    }
                } else {
                    emptyGaragePlaceholder
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 底部安全区统一承载「提示条 + 悬浮底栏」：ScrollView 自动让出高度，
        // 内容不会再被底栏或提示条压住（之前靠各页硬编码 76/86pt padding，提示条一出就遮住退出按钮）。
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if let notice = service.notice {
                    NoticeBar(notice: notice)
                        .allowsHitTesting(false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if activeCar != nil {
                    floatingGlassDock
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .animation(.easeOut(duration: 0.2), value: service.notice)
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
                    .padding(.horizontal, 19)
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
        // safeAreaInset 会给内容传入容器宽度提案；锁定理想宽度，避免标签被压缩成省略号。
        .fixedSize(horizontal: true, vertical: false)
    }

    private func syncSelectionFromLaunchOrDeepLink() {
        if let linked = service.deepLink {
            selectedVIN = linked.vin
            mode = .home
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
            case "vehicle", "tyres", "status": mode = .vehicle
            case "me", "profile", "garage": mode = .me
            default: mode = .home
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

// MARK: - Tab 1：首页（疏密有致、常用大 / 不常用小、满屏呼吸无死黑空洞）

struct HorizonCockpitView: View {
    @EnvironmentObject private var service: CarService
    @Environment(\.colorScheme) private var colorScheme
    let car: Car
    var stageReady: Bool = true
    let onSelectCar: (Car) -> Void

    private struct SheetRequest: Identifiable {
        let id = UUID()
        let sheet: ControlSheet
        var presetTemp: Double? = nil
        var presetDefrost: Bool = false
    }

    private enum Modal: String, Identifiable {
        case visualPicker, records, tripRecords
        var id: String { rawValue }
    }

    @State private var sheetRequest: SheetRequest?
    @State private var activeModal: Modal?
    @State private var visual: VehicleVisual = .default3D
    @State private var bodyStyle: CarBodyStyle = .suv
    @State private var paintFinish: CarPaintFinish = .glacierSilver
    @State private var showTyreBadges = false
    @State private var resetStageTrigger = 0
    @State private var showingRenameAlert = false
    @State private var renameDraft = ""

    private var supports3DViewing: Bool {
        if case .customUSDZ = visual { return true }
        return visual == .default3D
    }

    private var tyreWarningLabel: String? {
        for item in tyres {
            var isWarn = item["status"].text == "warning"
            if case .bool(let flag) = item["warning"] { isWarn = isWarn || flag }
            if isWarn {
                if case .number(let kpa) = item["pressure_kpa"], kpa > 0 {
                    return String(format: "胎压异常 %.1f", kpa / 100.0)
                }
                return "胎压异常"
            }
        }
        return nil
    }

    private var snapshot: CarSnapshot? { service.snapshot(for: car) }
    private var health: JSON { service.health(for: car) }
    private var tyres: [JSON] { health["tyres"].array ?? [] }
    private var carTickets: [CommandTicket] { service.pendingTickets(for: car) }
    private var busyAction: String? { service.busyAction }
    private var isDark: Bool { colorScheme == .dark }

    private var ambientAuraColor: Color {
        if snapshot?.engineOn == true { return Color(red: 0.96, green: 0.56, blue: 0.16) }
        if snapshot?.acOn == true { return Color(red: 0.20, green: 0.68, blue: 1.00) }
        if snapshot?.locked == false { return Theme.amber }
        return Theme.accent
    }

    var body: some View {
        GeometryReader { geo in
            // 按当前屏幕真实净高动态分配展车台与主控区，充分利用大屏（如 Pro Max）每一寸空间不留底部空洞。
            let availHeight = geo.size.height
            let hasElectric = snapshot?.batteryPercent != nil
                || snapshot?.electricRangeKm != nil
                || car.raw["powerType"].text == "2"
            let fixedHeight: CGFloat = 52 + (hasElectric ? 72 : 66) + 66 + 48 + 18
            let flexHeight = max(390, availHeight - fixedHeight)
            let stageHeight = min(358, max(224, flexHeight * 0.57))
            let bentoHeight = min(244, max(174, flexHeight - stageHeight))
            let lockCardWidth = min(166, max(146, (geo.size.width - 44) * 0.415))

            ZStack(alignment: .top) {
                RadialGradient(
                    colors: [
                        ambientAuraColor.opacity(isDark ? 0.24 : 0.13),
                        ambientAuraColor.opacity(isDark ? 0.07 : 0.03),
                        Color.clear,
                    ],
                    center: UnitPoint(x: 0.5, y: 0.16),
                    startRadius: 16,
                    endRadius: 340
                )
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.6), value: ambientAuraColor)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        cockpitHeader
                        VehicleStageView(
                            visual: visual,
                            vehicleName: car.name,
                            bodyStyle: bodyStyle,
                            paintFinish: paintFinish,
                            locked: snapshot?.locked,
                            engineOn: snapshot?.engineOn,
                            acOn: snapshot?.acOn,
                            isDark: isDark,
                            resetTrigger: resetStageTrigger,
                            stageReady: stageReady,
                            tyres: tyres,
                            showTyreBadges: showTyreBadges,
                            onCustomize: { activeModal = .visualPicker },
                            onReset: { resetStageTrigger += 1 }
                        )
                        .frame(height: stageHeight)
                        .padding(.horizontal, -16)
                        .overlay(alignment: .bottomTrailing) {
                            if supports3DViewing, !tyres.isEmpty {
                                let warnText = tyreWarningLabel
                                Button {
                                    // 纯视角切换不触发物理震动反馈，避免切换胎压时手机震一下
                                    showTyreBadges.toggle()
                                } label: {
                                    HStack(spacing: 5) {
                                        if !showTyreBadges, warnText != nil {
                                            Circle()
                                                .fill(Theme.tint(.bad))
                                                .frame(width: 6, height: 6)
                                        } else {
                                            Image(systemName: showTyreBadges ? "car.side.fill" : "gauge.with.dots.needle.33percent")
                                                .font(.system(size: 10.5, weight: .semibold))
                                        }
                                        Text(showTyreBadges ? "返回 3D" : (warnText ?? "胎压"))
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                    .foregroundStyle(
                                        showTyreBadges
                                            ? Theme.accent
                                            : (warnText != nil ? Theme.tint(.bad) : Color.primary.opacity(0.85))
                                    )
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .overlay(
                                        Capsule().strokeBorder(
                                            showTyreBadges
                                                ? Theme.accent.opacity(0.45)
                                                : (warnText != nil ? Theme.tint(.bad).opacity(0.48) : Theme.cardStroke),
                                            lineWidth: 0.9
                                        )
                                    )
                                }
                                .buttonStyle(.plain)
                                .padding(.trailing, 16)
                                .padding(.bottom, 4)
                            }
                        }

                        horizonRangeHUD
                        asymmetricBentoGrid(height: bentoHeight, lockWidth: lockCardWidth)
                        compactSecondaryBar
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 12)
                    .frame(minHeight: geo.size.height, alignment: .top)
                }
                .refreshable { await service.refreshAll(for: car) }
            }
        }
        .onAppear {
            loadVisualPreferences(for: car)
        }
        .onChange(of: car.vin) { _ in
            loadVisualPreferences(for: car)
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
                VehicleVisualPickerSheet(
                    car: car,
                    visual: $visual,
                    bodyStyle: $bodyStyle,
                    paintFinish: $paintFinish
                )
            case .records:
                NavigationStack { RecordsView(filterVIN: car.vin) }
            case .tripRecords:
                NavigationStack { TripRecordView(car: car) }
            }
        }
        .alert("自定义车辆名称", isPresented: $showingRenameAlert) {
            TextField("例如：我的艾瑞泽 8", text: $renameDraft)
            Button("保存") {
                service.setCustomName(renameDraft, for: car)
            }
            if service.hasCustomName(for: car) {
                Button("恢复默认", role: .destructive) {
                    service.setCustomName("", for: car)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅修改本机与小组件显示名，不影响 3D 艾瑞泽 8 车模与控车协议。")
        }
    }

    private func loadVisualPreferences(for target: Car) {
        visual = VehicleVisualStore.load(for: target.vin)
        bodyStyle = VehicleVisualStore.loadBodyStyle(for: target.vin, vehicleName: target.name)
        paintFinish = VehicleVisualStore.loadPaint(for: target.vin)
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
        } else if target == "tyres" {
            showTyreBadges = true
        }
    }

    // MARK: - 1. 极简顶栏

    private var cockpitHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Button {
                        Haptics.tap()
                        renameDraft = service.displayName(for: car)
                        showingRenameAlert = true
                    } label: {
                        HStack(spacing: 5) {
                            Text(service.displayName(for: car))
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Image(systemName: "pencil")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("点击修改车辆名称")

                    if service.demo {
                        Text("DEMO")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.tint(.warn))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.tint(.warn).opacity(0.15), in: Capsule())
                    }

                    if service.cars.count > 1 {
                        Menu {
                            ForEach(service.cars) { item in
                                Button {
                                    Haptics.tap()
                                    onSelectCar(item)
                                } label: {
                                    HStack {
                                        Text(service.displayName(for: item))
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

                let failed = service.lastRefreshFailed[car.vin] == true
                HStack(spacing: 6) {
                    Circle()
                        .fill(failed ? Theme.tint(.warn) : (snapshot == nil ? Theme.tint(.neutral) : Theme.tint(.ok)))
                        .frame(width: 6, height: 6)
                    Text(headerSubtitle(failed: failed))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(failed ? Theme.tint(.warn) : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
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

    private func headerSubtitle(failed: Bool) -> String {
        let platePrefix = car.maskedPlate.isEmpty ? "" : "\(car.maskedPlate) · "
        if failed {
            return "\(platePrefix)同步失败（显示本地缓存）"
        }
        guard let snap = snapshot else { return "\(platePrefix)尚未同步" }
        if let rawTime = snap.dataTime, !rawTime.isEmpty {
            let shortCloud = rawTime.count >= 16 ? String(rawTime.dropFirst(5).prefix(11)) : rawTime
            return "\(platePrefix)车端 \(shortCloud)"
        }
        return "\(platePrefix)\(snap.updatedLabel)"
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

    // MARK: - 2. Horizon HUD 5 段刻度油电标尺

    private var averageFuelText: String? {
        let raw = service.state(for: car)["averageFuel"]
        let num: Double?
        switch raw {
        case .number(let n) where n.isFinite: num = n
        case .string(let s): num = Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        default: num = nil
        }
        guard let num, num > 0, num < 50 else { return nil }
        return String(format: "%.1f", num)
    }

    private var horizonRangeHUD: some View {
        let hasElectric = snapshot?.batteryPercent != nil
            || snapshot?.electricRangeKm != nil
            || car.raw["powerType"].text == "2"

        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(snapshot?.rangeText ?? "—")
                        .font(Theme.numeric(30, .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("km")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Text("\(hasElectric ? "综合续航" : "剩余续航") · \(formattedOdometer) km")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 126, alignment: .leading)

            VStack(spacing: 8) {
                if hasElectric {
                    segmentedGaugeRow(
                        icon: "bolt.fill",
                        label: snapshot?.electricRangeText.map { "电 \($0)km" } ?? "电量",
                        valueText: snapshot?.batteryText ?? "—",
                        percent: snapshot?.batteryPercent,
                        color: Theme.tint(.ok)
                    )
                }
                segmentedGaugeRow(
                    icon: "fuelpump.fill",
                    label: "燃油",
                    valueText: snapshot?.fuelText ?? "—",
                    percent: snapshot?.fuelPercent,
                    color: Theme.amber
                )
                if !hasElectric, let avgFuel = averageFuelText {
                    HStack(spacing: 7) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 11)
                        Text("平均油耗")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Text("\(avgFuel) L/100km")
                            .font(Theme.numeric(11.5, .semibold))
                            .foregroundStyle(.primary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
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
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 11)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 54, alignment: .leading)
                .lineLimit(1)

            HStack(spacing: 3.5) {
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
                    .frame(height: 5.5)
                }
            }

            Text(valueText)
                .font(Theme.numeric(12, .bold))
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var formattedOdometer: String {
        guard let km = snapshot?.odometerKm else { return "—" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: km)) ?? CarSnapshot.trim(km)
    }

    // MARK: - 3. 舒展高频非对称 Bento 主控区（常用功能大而从容）

    private func asymmetricBentoGrid(height: CGFloat, lockWidth: CGFloat) -> some View {
        HStack(spacing: 12) {
            // 左大卡（门锁与安全主控）
            lockHeroBentoCard
                .frame(width: lockWidth)

            // 右上下双大卡（座舱气候内置冷暖一键丸子 + 远程启动）
            VStack(spacing: 12) {
                climateHeroTile
                engineHeroTile
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: height)
    }

    private var lockHeroBentoCard: some View {
        let locked = snapshot?.locked
        let isUnlocked = locked == false
        let isUnknown = locked == nil
        let loading = busyAction == "锁车" || busyAction == "解锁"
        return Button {
            Haptics.tap()
            sheetRequest = SheetRequest(sheet: .lock)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Circle()
                        .fill(
                            isUnknown
                                ? Color.white.opacity(0.45)
                                : (isUnlocked ? Color.white : Color(red: 0.45, green: 0.96, blue: 0.72))
                        )
                        .frame(width: 7.5, height: 7.5)
                    Spacer()
                    Text(service.demo ? "模拟" : "车门锁")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(.white.opacity(0.15), in: Capsule())
                }

                Spacer()

                ZStack {
                    Circle()
                        .fill(.white.opacity(0.18))
                        .frame(width: 56, height: 56)
                    if loading {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: isUnknown ? "lock.slash" : (isUnlocked ? "lock.open.fill" : "lock.fill"))
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }

                Spacer()

                VStack(alignment: .leading, spacing: 3) {
                    Text(snapshot?.lockText ?? "门锁未知")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(isUnknown ? "状态未知 · 轻点控制" : "轻点锁车 / 解锁")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: isUnknown
                        ? [Color(red: 0.34, green: 0.38, blue: 0.46), Color(red: 0.22, green: 0.25, blue: 0.32)]
                        : (isUnlocked
                            ? [Color(red: 0.92, green: 0.48, blue: 0.12), Color(red: 0.76, green: 0.30, blue: 0.08)]
                            : (isDark
                               ? [Color(red: 0.17, green: 0.30, blue: 0.66), Color(red: 0.10, green: 0.16, blue: 0.36)]
                               : [Color(red: 0.16, green: 0.32, blue: 0.84), Color(red: 0.10, green: 0.20, blue: 0.58)])),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .shadow(
                color: (isUnknown ? Color.black : (isUnlocked ? Theme.amber : Theme.accent)).opacity(isDark ? 0.28 : 0.20),
                radius: 16, x: 0, y: 8
            )
        }
        .buttonStyle(.plain)
        .disabled(busyAction != nil)
    }

    private var climateHeroTile: some View {
        let acState = snapshot?.acOn
        let active = acState == true
        let activeColor = Color(red: 0.18, green: 0.62, blue: 1.0)
        let loading = busyAction?.contains("空调") == true || busyAction?.contains("除霜") == true
        let badgeText = acState == true ? "ON" : (acState == false ? "OFF" : "—")

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                Haptics.tap()
                sheetRequest = SheetRequest(sheet: .climate)
            } label: {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(active ? activeColor : Theme.elevatedSurface)
                        if loading {
                            ProgressView().scaleEffect(0.7).tint(active ? .white : Theme.accent)
                        } else {
                            Image(systemName: "wind")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(active ? .white : .primary)
                        }
                    }
                    .frame(width: 40, height: 40)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("座舱气候")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 4)
                            Text(badgeText)
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle(active ? activeColor : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(active ? activeColor.opacity(0.16) : Theme.elevatedSurface, in: Capsule())
                        }
                        Text(active ? "空调运行中" : (acState == nil ? "温控与除霜（状态未知）" : "温控与前后除霜"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(active ? activeColor : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(busyAction != nil)

            // 内置高频冷暖快捷丸子（不再另占一整行）
            HStack(spacing: 7) {
                Button {
                    Haptics.tap()
                    sheetRequest = SheetRequest(sheet: .climate, presetTemp: 18, presetDefrost: false)
                } label: {
                    Label("凉爽 18°", systemImage: "snowflake")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.22, green: 0.66, blue: 0.98))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Theme.elevatedSurface, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(busyAction != nil)

                Button {
                    Haptics.tap()
                    sheetRequest = SheetRequest(sheet: .climate, presetTemp: 28, presetDefrost: car.platform != "2")
                } label: {
                    Label("暖车 28°", systemImage: "flame.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.amber)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Theme.elevatedSurface, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(busyAction != nil)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.card)
                .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(active ? activeColor.opacity(0.45) : Theme.cardStroke, lineWidth: 1)
        )
    }

    private var engineHeroTile: some View {
        let engineState = snapshot?.engineOn
        let active = engineState == true
        let loading = busyAction == "启动发动机" || busyAction == "熄火"
        let badgeText = engineState == true ? "运行中" : (engineState == false ? "待命" : "—")

        return Button {
            Haptics.tap()
            sheetRequest = SheetRequest(sheet: .engine)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(active ? Theme.amber : Theme.elevatedSurface)
                    if loading {
                        ProgressView().scaleEffect(0.7).tint(active ? .white : Theme.accent)
                    } else {
                        Image(systemName: "power")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(active ? .white : .primary)
                    }
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("远程启动")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 4)
                        Text(badgeText)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(active ? Theme.amber : .secondary)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(active ? Theme.amber.opacity(0.16) : Theme.elevatedSurface, in: Capsule())
                    }
                    Text(active ? "运行中，点击可熄火" : "提前热车或座舱供电")
                        .font(.system(size: 11.5))
                        .foregroundStyle(active ? Theme.amber : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                }
            }
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.card)
                    .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 4)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(active ? Theme.amber.opacity(0.45) : Theme.cardStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(busyAction != nil)
    }

    // MARK: - 4. 不常用功能：按车型平台自适应 5 键条

    private var compactSecondaryBar: some View {
        HStack(spacing: 8) {
            miniActionKey(icon: "speaker.wave.2", title: "寻车", loading: busyAction?.contains("寻车") == true || busyAction == "闪灯鸣笛") {
                sheetRequest = SheetRequest(sheet: .findCar)
            }
            miniActionKey(icon: "rectangle.split.3x1", title: "车窗", loading: busyAction?.contains("窗") == true) {
                sheetRequest = SheetRequest(sheet: .window)
            }
            miniActionKey(icon: "car.side.rear.open", title: "尾门", loading: busyAction?.contains("尾门") == true || busyAction?.contains("前备箱") == true) {
                sheetRequest = SheetRequest(sheet: .tailgate)
            }
            miniActionKey(icon: "carseat.left", title: "座椅", loading: busyAction?.contains("座椅") == true) {
                sheetRequest = SheetRequest(sheet: .seat)
            }
            if car.platform == "1" {
                // DTSP 不支持天窗/方向盘加热，替换为平台专属的行程记录直达
                miniActionKey(icon: "map", title: "行程", loading: busyAction == "读取行程记录") {
                    activeModal = .tripRecords
                }
            } else {
                miniActionKey(icon: "sun.max", title: "天窗", loading: busyAction?.contains("天窗") == true || busyAction?.contains("方向盘") == true) {
                    sheetRequest = SheetRequest(sheet: .sunroof)
                }
            }
        }
    }

    private func miniActionKey(icon: String, title: String, loading: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 5) {
                if loading {
                    ProgressView().scaleEffect(0.7).frame(height: 19)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(height: 19)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.cardStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(busyAction != nil)
    }

    // MARK: - 5. 胎压入口已移回「车辆」页（首页不再重复展示胎压微条）

}

// MARK: - 二级页顶栏（与首页自定义顶栏对齐，替代大标题导航栏的整块留白）

private struct TabPageHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }
}

// MARK: - Tab 2：车辆（面向车主的清爽视图：行程记录、车辆位置、外观车漆、蓝牙钥匙）

struct VehicleTabView: View {
    @EnvironmentObject private var service: CarService
    let car: Car

    @State private var showVisualPicker = false
    @State private var showBLEDiagnostic = false
    @State private var showTripRecords = false
    @State private var showChargeControl = false
    @State private var visual: VehicleVisual = .default3D
    @State private var bodyStyle: CarBodyStyle = .suv
    @State private var paintFinish: CarPaintFinish = .glacierSilver
    @State private var mapRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737),
        span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
    )
    @State private var mapCenteredForKey = ""
    @State private var locationAddress: String = ""
    @State private var geocodedCoordKey = ""

    private var state: JSON { service.state(for: car) }

    /// 仅当车辆具备电池/混动信息且所属通道支持远程充电时才显示充电入口（纯燃油车隐藏）。
    private var supportsRemoteCharge: Bool {
        guard car.platform != "1" else { return false }
        let snap = service.snapshot(for: car)
        return snap?.batteryPercent != nil || snap?.electricRangeKm != nil || car.raw["powerType"].text == "2"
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

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                TabPageHeader(title: "车辆", subtitle: "行程 · 位置 · 外观 · 蓝牙钥匙")
                vehicleToolsCard
                positionCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .refreshable { await service.refreshAll(for: car) }
        .background(Theme.background.ignoresSafeArea())
        .onAppear {
            syncVehicleLocalState()
            handleOpenArg()
        }
        .onChange(of: car.vin) { _ in
            syncVehicleLocalState()
            handleOpenArg()
        }
        .sheet(isPresented: $showVisualPicker) {
            VehicleVisualPickerSheet(
                car: car,
                visual: $visual,
                bodyStyle: $bodyStyle,
                paintFinish: $paintFinish
            )
        }
        .sheet(isPresented: $showTripRecords) {
            NavigationStack { TripRecordView(car: car) }
        }
        .sheet(isPresented: $showChargeControl) {
            ControlSheetHost(car: car, sheet: .charge)
        }
        .sheet(isPresented: $showBLEDiagnostic) {
            NavigationStack { BLEKeyDiagnosticView(car: car) }
        }
    }

    private func syncVehicleLocalState() {
        visual = VehicleVisualStore.load(for: car.vin)
        bodyStyle = VehicleVisualStore.loadBodyStyle(for: car.vin, vehicleName: car.name)
        paintFinish = VehicleVisualStore.loadPaint(for: car.vin)
        if let c = coordinate {
            let key = "\(car.vin)|\(String(format: "%.4f", c.lat))|\(String(format: "%.4f", c.lon))"
            if mapCenteredForKey != key {
                mapCenteredForKey = key
                mapRegion = MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon),
                    span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
                )
            }
            if geocodedCoordKey != key {
                geocodedCoordKey = key
                locationAddress = ""
                Task {
                    let resolved = await PlaceGeocoder.shared.resolve(lat: c.lat, lon: c.lon)
                    if geocodedCoordKey == key {
                        locationAddress = resolved
                    }
                }
            }
        }
    }

    /// 调试/截图启动参数：`-screen vehicle -open trip` / `-open ble`。
    private func handleOpenArg() {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "-open"), args.indices.contains(index + 1) else { return }
        switch args[index + 1].lowercased() {
        case "trip":
            showTripRecords = true
        case "visual", "car":
            showVisualPicker = true
        case "ble", "bluetooth":
            showBLEDiagnostic = true
        default:
            break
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
                        item.name = service.displayName(for: car)
                        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                    } label: {
                        Label("导航前往", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if let c = coordinate {
                Map(
                    coordinateRegion: $mapRegion,
                    interactionModes: [.zoom, .pan],
                    annotationItems: [MapPin(coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon))]
                ) { pin in
                    MapMarker(coordinate: pin.coordinate, tint: Theme.accent)
                }
                .frame(height: 176)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .onAppear { syncVehicleLocalState() }

                HStack(spacing: 6) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                    Text(locationAddress.isEmpty ? "正在解析停放位置…" : locationAddress)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            } else {
                Text("暂未获取到车辆停放位置，刷新车况或鸣笛寻车后会自动更新。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var vehicleToolsCard: some View {
        VStack(spacing: 0) {
            if car.platform == "1" {
                Button {
                    Haptics.tap()
                    showTripRecords = true
                } label: {
                    toolRow(icon: "map.fill", title: "行程记录", detail: "轨迹 · 里程 · 均速")
                }
                .buttonStyle(.plain)

                Divider().padding(.leading, 48)
            }

            Button {
                Haptics.tap()
                showVisualPicker = true
            } label: {
                toolRow(icon: "paintbrush.fill", title: "爱车外观与名称", detail: "\(paintFinish.displayName)")
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 48)

            Button {
                Haptics.tap()
                showBLEDiagnostic = true
            } label: {
                toolRow(icon: "dot.radiowaves.left.and.right", title: "蓝牙钥匙探测", detail: "靠近车旁扫描")
            }
            .buttonStyle(.plain)

            if supportsRemoteCharge {
                Divider().padding(.leading, 48)

                Button {
                    Haptics.tap()
                    showChargeControl = true
                } label: {
                    toolRow(
                        icon: "bolt.batteryblock.fill",
                        title: "远程充电",
                        detail: service.snapshot(for: car)?.batteryText ?? "启停控制"
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .card(padding: 6, radius: 18)
    }

    private func toolRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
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

// MARK: - Tab 3：我的（车主档案、外观主题、小组件、指令记录与账号安全）

struct ProfileTabView: View {
    @EnvironmentObject private var service: CarService
    @AppStorage("appThemeMode") private var themeMode: String = "system"
    @AppStorage(SplashStyle.storageKey) private var splashStyleRaw: String = SplashStyle.arrizo8.rawValue
    let activeCar: Car
    let onSelectCar: (Car) -> Void

    @State private var showRecords = false
    @State private var showWidgetPreview = false
    @State private var showSplashPreview = false
    @State private var showDeveloperTools = false
    @State private var confirmingLogout = false

    private var selectedSplashStyle: SplashStyle {
        SplashStyle(rawValue: splashStyleRaw) ?? .arrizo8
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                TabPageHeader(title: "我的", subtitle: "账号 · 外观主题 · 小组件")
                ownerProfileCard

                // 外观主题与开启动画设置（随时在 App 内切换与预览）
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "外观显示", icon: "circle.lefthalf.filled")
                    Picker("外观模式", selection: $themeMode) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }
                    .pickerStyle(.segmented)

                    Divider()

                    HStack {
                        Label("开启动画", systemImage: "sparkles")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            Haptics.tap()
                            showSplashPreview = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("预览")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Picker("开启动画", selection: $splashStyleRaw) {
                        ForEach(SplashStyle.allCases) { style in
                            Text(style.displayName).tag(style.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .card(padding: 14, radius: 18)

                // 常用个人功能（只保留普通车主用得上的清爽条目）
                VStack(spacing: 0) {
                    Button {
                        showRecords = true
                    } label: {
                        menuRow(icon: "clock.arrow.circlepath", title: "控车记录", detail: "\(service.pending.count) 条")
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 46)

                    Button {
                        showWidgetPreview = true
                    } label: {
                        menuRow(icon: "square.grid.2x2", title: "桌面小组件", detail: "长按桌面添加")
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 46)

                    Button {
                        Task { await service.refreshAll() }
                    } label: {
                        menuRow(icon: "arrow.clockwise", title: "刷新车况数据", detail: "立即同步")
                    }
                    .buttonStyle(.plain)
                }
                .card(padding: 6, radius: 18)

                // 仅当账号绑定多辆车时展示紧凑切换栏，单车车主界面干净不冗余
                if service.cars.count > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "切换绑定车辆", icon: "arrow.left.arrow.right", trailing: "\(service.cars.count) 辆")
                        VStack(spacing: 8) {
                            ForEach(service.cars) { car in
                                let selected = car.vin == activeCar.vin
                                Button {
                                    Haptics.tap()
                                    onSelectCar(car)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: selected ? "checkmark.circle.fill" : "car.side")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(selected ? Theme.accent : .secondary)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(service.displayName(for: car))
                                                .font(.system(size: 14.5, weight: .semibold))
                                                .foregroundStyle(.primary)
                                            Text("\(car.maskedPlate.isEmpty ? "" : "\(car.maskedPlate) · ")车架号 \(car.maskedVIN)")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if selected {
                                            Text("当前")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(Theme.accent)
                                        }
                                    }
                                    .padding(12)
                                    .background(
                                        selected ? Theme.accent.opacity(0.10) : Theme.elevatedSurface,
                                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .card(padding: 14, radius: 18)
                }

                // 专业协议与调试项统一收拢到次级页面，普通日常使用完全不打扰
                Button {
                    Haptics.tap()
                    showDeveloperTools = true
                } label: {
                    menuRow(icon: "wrench.and.screwdriver", title: "高级与开发者工具", detail: "协议目录 · 权限诊断")
                }
                .buttonStyle(.plain)
                .card(padding: 6, radius: 18)

                // 安全边界与会话退出
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.tint(.ok))
                        Text("登录凭证仅保存在本机安全钥匙串中，控车指令绝不自动重复下发。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)

                    Button(role: .destructive) {
                        confirmingLogout = true
                    } label: {
                        Text(service.demo ? "退出演示模式" : "退出登录")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(Theme.tint(.bad))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardStroke))
                    }
                    .buttonStyle(.plain)
                    .confirmationDialog(
                        service.demo ? "确认退出演示模式？" : "退出登录将清除本机会话凭证，确认继续？",
                        isPresented: $confirmingLogout,
                        titleVisibility: .visible
                    ) {
                        Button(service.demo ? "确认退出" : "确认退出登录", role: .destructive) {
                            service.logout()
                        }
                        Button("取消", role: .cancel) {}
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $showRecords) {
            NavigationStack { RecordsView() }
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
        .fullScreenCover(isPresented: $showSplashPreview) {
            CherySplashView(style: selectedSplashStyle, allowHoldFlag: false) {
                showSplashPreview = false
            }
        }
        .sheet(isPresented: $showDeveloperTools) {
            NavigationStack { DeveloperToolsView(car: activeCar) }
        }
    }

    private var ownerProfileCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.heroGradient)
                Image(systemName: "person.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(service.demo ? "奇瑞车主（演示）" : "奇瑞车主")
                        .font(.system(size: 18, weight: .bold))
                    StatusChip(
                        text: service.demo ? "离线模拟" : "已登录",
                        tone: service.demo ? .warn : .ok
                    )
                }
                Text("当前爱车：\(service.displayName(for: activeCar))\(activeCar.maskedPlate.isEmpty ? "" : " · \(activeCar.maskedPlate)")")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("车架号 \(activeCar.maskedVIN)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .card(padding: 16, radius: 20)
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

// MARK: - 坐标反地理编码缓存（将经纬度转为中文街道/地标）

actor PlaceGeocoder {
    static let shared = PlaceGeocoder()
    private var cache: [String: String] = [:]

    func resolve(lat: Double, lon: Double) async -> String {
        let key = String(format: "%.4f,%.4f", lat, lon)
        if let hit = cache[key] { return hit }
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: lat, longitude: lon)
        if let marks = try? await geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "zh_CN")),
           let pm = marks.first {
            let formatted = Self.format(placemark: pm)
            if !formatted.isEmpty {
                cache[key] = formatted
                return formatted
            }
        }
        return String(format: "%.4f, %.4f", lat, lon)
    }

    private static func format(placemark pm: CLPlacemark) -> String {
        let district = pm.subLocality ?? pm.locality ?? ""
        let road = pm.thoroughfare ?? ""
        let number = pm.subThoroughfare ?? ""
        let poi = pm.name ?? ""

        var parts: [String] = []
        if !district.isEmpty { parts.append(district) }
        if !road.isEmpty {
            let street = number.isEmpty ? road : "\(road)\(number)"
            if !parts.contains(street) { parts.append(street) }
        }
        if parts.isEmpty, !poi.isEmpty {
            parts.append(poi)
        } else if !poi.isEmpty, !poi.contains(road), poi.count <= 18 {
            parts.append(poi)
        }
        if parts.isEmpty, let city = pm.locality {
            parts.append(city)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 高级与开发者工具（二级收纳页：仅供协议调试，不打扰日常车主使用）

private struct DeveloperToolsView: View {
    let car: Car
    @EnvironmentObject private var service: CarService
    @Environment(\.dismiss) private var dismiss

    @State private var showCatalog = false
    @State private var showSTSPFeatures = false
    @State private var showNtspRead = false
    @State private var showControlPinSheet = false
    @State private var controlPinInput = ""

    private var permissions: JSON { service.permissions(for: car) }
    private var features: JSON { service.features(for: car) }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Theme.accent)
                    Text("以下为底层云端协议与调试入口，日常控车在「首页」和「车辆」页操作即可，无需在此配置。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(padding: 13, radius: 16)

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "当前车辆协议信息", icon: "cpu")
                    infoRow("通道平台", value: "\(car.platformName) (platform=\(car.platform))")
                    Divider()
                    infoRow("云端原始车型码", value: car.raw["vehicleName"].text.isEmpty ? "—" : car.raw["vehicleName"].text)
                    Divider()
                    infoRow("VIN", value: car.maskedVIN)
                }
                .card(padding: 14, radius: 18)

                VStack(spacing: 0) {
                    Button {
                        controlPinInput = ""
                        showControlPinSheet = true
                    } label: {
                        devRow(
                            icon: "key.fill",
                            title: "车控安全密码（x-Rc-Pwd）",
                            detail: service.hasControlCredential ? "已设（仅内存）" : "未设置"
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 46)

                    Button {
                        showCatalog = true
                    } label: {
                        devRow(icon: "slider.horizontal.3", title: "全部协议动作目录", detail: "\(ControlCatalog.definitions.count) 项")
                    }
                    .buttonStyle(.plain)

                    if car.platform == "2" {
                        Divider().padding(.leading, 46)
                        Button {
                            showSTSPFeatures = true
                        } label: {
                            devRow(icon: "sparkles", title: "STSP 高级功能", detail: "\(STSPFeatureCatalog.all.count) 项")
                        }
                        .buttonStyle(.plain)
                    }

                    if car.platform == "0" {
                        Divider().padding(.leading, 46)
                        Button {
                            showNtspRead = true
                        } label: {
                            devRow(icon: "doc.text.magnifyingglass", title: "NTSP 只读车况探测", detail: "\(CarService.ntspReadRoutes.count) 条")
                        }
                        .buttonStyle(.plain)
                    }
                }
                .card(padding: 6, radius: 18)

                CapabilityCard(car: car, features: features, permissions: permissions)
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("高级与开发者工具")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        }
        .sheet(isPresented: $showCatalog) {
            NavigationStack { ControlCatalogView(car: car) }
        }
        .sheet(isPresented: $showSTSPFeatures) {
            NavigationStack { STSPFeaturesView(car: car) }
        }
        .sheet(isPresented: $showNtspRead) {
            NavigationStack { NTSPReadQueryView(car: car) }
        }
        .sheet(isPresented: $showControlPinSheet) {
            NavigationStack {
                Form {
                    Section {
                        SecureField("输入车控安全密码（可选）", text: $controlPinInput)
                    } header: {
                        Text("内存态安全凭据")
                    } footer: {
                        Text("该凭据仅存于当前进程内存（请求头 x-Rc-Pwd），绝不写入磁盘或 Keychain，重启 App 自动失效。")
                    }
                    Section {
                        Button("保存至内存") {
                            Task {
                                await service.setControlCredential(controlPinInput)
                                showControlPinSheet = false
                            }
                        }
                        if service.hasControlCredential {
                            Button("清空内存凭据", role: .destructive) {
                                Task {
                                    await service.setControlCredential("")
                                    showControlPinSheet = false
                                }
                            }
                        }
                    }
                }
                .navigationTitle("车控安全密码")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { showControlPinSheet = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func infoRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12.5)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 12, design: .monospaced)).multilineTextAlignment(.trailing)
        }
    }

    private func devRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
            Text(title).font(.system(size: 14.5, weight: .medium)).foregroundStyle(.primary)
            Spacer()
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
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
            if let notice = service.notice {
                Section {
                    NoticeBar(notice: notice)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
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

// MARK: - NTSP 只读路由探测（SDK Routes.read，不下发车控指令）

struct NTSPReadQueryView: View {
    let car: Car
    @EnvironmentObject private var service: CarService
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPath: String = "/asd/v1/rt/data"
    @State private var output: String = ""
    @State private var loading = false

    private var sortedRoutes: [(path: String, label: String)] { CarService.ntspReadRoutes }

    var body: some View {
        Form {
            Section("选择 NTSP 只读路由") {
                Picker("路由路径", selection: $selectedPath) {
                    ForEach(sortedRoutes, id: \.path) { item in
                        Text(item.label).tag(item.path)
                    }
                }
                Button {
                    Task { await runQuery() }
                } label: {
                    HStack {
                        if loading { ProgressView().scaleEffect(0.8) }
                        Text(loading ? "查询中…" : "发起只读查询")
                    }
                }
                .disabled(loading || service.busyAction != nil)
            }

            if !output.isEmpty {
                Section("返回结果（原始 JSON）") {
                    Text(output)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("NTSP 只读车况探测")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        }
        .onAppear {
            if !sortedRoutes.contains(where: { $0.path == selectedPath }), let first = sortedRoutes.first {
                selectedPath = first.path
            }
        }
    }

    private func runQuery() async {
        loading = true
        let result = await service.queryNtspRead(car: car, path: selectedPath)
        switch result {
        case .success(let json):
            output = (try? json.compact()) ?? "{}"
        case .failure(let error):
            output = "查询失败：\(error.localizedDescription)"
        }
        loading = false
    }
}
