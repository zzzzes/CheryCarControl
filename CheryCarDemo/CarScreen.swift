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
        VStack(spacing: 16) {
            Image(systemName: "car.side")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.secondary)

            Text("当前账号下没有可用车辆")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                if let err = service.lastLoadCarsError {
                    Text("拉取失败：\(err)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.tint(.bad))
                } else if let rawCount = service.lastRawVehicleCount, rawCount > 0 {
                    Text("云端返回了 \(rawCount) 条车辆记录，但均未携带有效的 17 位车架号，暂无法显示。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.tint(.warn))
                } else {
                    Text("常见原因：\n1. 该车绑定在「智云互联 / 星途 / 捷途 / 奇瑞新能源」等独立 App，而非「奇瑞汽车」App（当前仅支持奇瑞汽车 App 账号）；\n2. 车辆尚未在官方 App 完成扫码绑车与实名认证，或该配置未配备 T-Box 车联网模块。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: 340, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardStroke))

            HStack(spacing: 12) {
                Button {
                    Task { await service.loadCars() }
                } label: {
                    HStack(spacing: 6) {
                        if service.busyAction != nil { ProgressView().scaleEffect(0.8) }
                        Text("重新拉取")
                    }
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(service.busyAction != nil)

                Button {
                    service.logout()
                } label: {
                    Text("切换账号")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(service.busyAction != nil)
            }
            .frame(maxWidth: 300)
        }
        .padding(.horizontal, 24)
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
    @State private var paintFinish: CarPaintFinish = .glacierSilver
    @State private var showTyreBadges = false
    @State private var resetStageTrigger = 0
    @State private var showingRenameAlert = false
    @State private var renameDraft = ""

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
                            vehicleName: car.name,
                            bodyStyle: CarBodyStyle.defaultStyle(forVehicleName: car.name),
                            paintFinish: paintFinish,
                            locked: snapshot?.locked,
                            engineOn: snapshot?.engineOn,
                            acOn: snapshot?.acOn,
                            isDark: isDark,
                            resetTrigger: resetStageTrigger,
                            stageReady: stageReady,
                            tyres: tyres,
                            showTyreBadges: showTyreBadges
                        )
                        .frame(height: stageHeight)
                        .padding(.horizontal, -16)
                        .overlay(alignment: .bottomTrailing) {
                            if showTyreBadges || !tyres.isEmpty {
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
                VStack(spacing: 20) {
                    Text("车身颜色").font(.headline)
                    HStack(spacing: 4) {
                        ForEach(CarPaintFinish.allCases) { finish in
                            Button {
                                paintFinish = finish
                                VehicleVisualStore.savePaint(finish, for: car.vin)
                                activeModal = nil
                            } label: {
                                VStack(spacing: 8) {
                                    Circle()
                                        .fill(Color(uiColor: finish.uiColor(isDark: isDark)))
                                        .frame(width: 38, height: 38)
                                        .overlay(Circle().stroke(Theme.cardStroke))
                                        .padding(4)
                                        .overlay(Circle().stroke(finish == paintFinish ? Theme.accent : .clear, lineWidth: 2))
                                    Text(finish.displayName).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(finish == paintFinish ? .isSelected : [])
                        }
                    }
                }
                .padding(.horizontal, 12)
                .presentationDetents([.height(182)])
                .presentationDragIndicator(.visible)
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
        }
    }

    private func loadVisualPreferences(for target: Car) {
        paintFinish = VehicleVisualStore.loadPaint(for: target.vin)
        showTyreBadges = false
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
                        Text("演示")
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
                .accessibilityLabel("刷新车况")
                headerIconButton(icon: "paintpalette.fill", loading: false) {
                    activeModal = .visualPicker
                }
                .accessibilityLabel("车身颜色")
                .accessibilityValue(paintFinish.displayName)
                headerIconButton(icon: "clock.arrow.circlepath", loading: false, badge: !carTickets.isEmpty) {
                    activeModal = .records
                }
                .accessibilityLabel("控车记录")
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
            VStack(alignment: .leading, spacing: 2) {
                Text(hasElectric ? "综合续航" : "剩余续航")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(snapshot?.rangeText ?? "—")
                        .font(Theme.numeric(30, .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("km")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 116, alignment: .leading)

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
        let badgeText = acState == true ? "开" : (acState == false ? "关" : "—")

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
                            Text("车内空调")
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
                        Text(active ? "空调运行中" : (acState == nil ? "状态未知" : "温控与前后除霜"))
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

// MARK: - 车辆位置与导航

enum CarMapProvider: String, CaseIterable {
    case amap, apple
    var name: String { self == .amap ? "高德地图" : "Apple 地图" }

    private static func isValid(_ point: CLLocationCoordinate2D) -> Bool {
        CLLocationCoordinate2DIsValid(point) && (point.latitude != 0 || point.longitude != 0)
    }

    private func amapURL(_ base: String, items: [(String, String)]) -> URL? {
        guard var url = URLComponents(string: base) else { return nil }
        url.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        return url.url
    }

    /// 点击地图预览直接跳进所选地图查看车辆标点。
    @MainActor
    func openLocation(at point: CLLocationCoordinate2D, name: String) async -> Bool {
        guard Self.isValid(point) else { return false }
        let label = name.isEmpty ? "车辆位置" : name
        switch self {
        case .apple:
            let item = MKMapItem(placemark: MKPlacemark(coordinate: point))
            item.name = label
            return item.openInMaps()
        case .amap:
            let lat = String(point.latitude), lon = String(point.longitude)
            if let native = amapURL("iosamap://viewMap", items: [
                ("sourceApplication", "CheryCarDemo"),
                ("poiname", label),
                ("lat", lat),
                ("lon", lon),
                ("dev", "0"),
            ]), await UIApplication.shared.open(native) { return true }
            guard let web = amapURL("https://uri.amap.com/marker", items: [
                ("position", "\(lon),\(lat)"),
                ("name", label),
                ("src", "CheryCarDemo"),
                ("callnative", "1"),
            ]) else { return false }
            return await UIApplication.shared.open(web)
        }
    }

    /// 导航找车 / 导航到终点：直接弹出对应地图路线页。
    @MainActor
    func navigate(to point: CLLocationCoordinate2D, name: String, walking: Bool) async -> Bool {
        guard Self.isValid(point) else { return false }
        let label = name.isEmpty ? "车辆位置" : name
        switch self {
        case .apple:
            let item = MKMapItem(placemark: MKPlacemark(coordinate: point))
            item.name = label
            let mode = walking ? MKLaunchOptionsDirectionsModeWalking : MKLaunchOptionsDirectionsModeDriving
            return item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: mode])
        case .amap:
            let lat = String(point.latitude), lon = String(point.longitude)
            if let native = amapURL("iosamap://path", items: [
                ("sourceApplication", "CheryCarDemo"),
                ("dlat", lat),
                ("dlon", lon),
                ("dname", label),
                ("dev", "0"),
                ("t", walking ? "2" : "0"),
            ]), await UIApplication.shared.open(native) { return true }
            guard let web = amapURL("https://uri.amap.com/navigation", items: [
                ("to", "\(lon),\(lat),\(label)"),
                ("mode", walking ? "walk" : "car"),
                ("src", "CheryCarDemo"),
                ("callnative", "1"),
            ]) else { return false }
            return await UIApplication.shared.open(web)
        }
    }
}

struct CarDirectionsButton: View {
    let point: CLLocationCoordinate2D
    var title = "导航找车"
    var placeName = "车辆位置"
    var walking = true
    @State private var choosingMap = false
    @State private var openFailed = false

    var body: some View {
        Button {
            Haptics.tap()
            choosingMap = true
        } label: {
            Label(title, systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                .font(.subheadline.weight(.semibold))
        }
        .confirmationDialog("选择导航地图", isPresented: $choosingMap, titleVisibility: .visible) {
            ForEach(CarMapProvider.allCases, id: \.self) { provider in
                Button(provider.name) { open(with: provider) }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("无法打开地图，请换用其他地图试试", isPresented: $openFailed) { Button("好", role: .cancel) {} }
    }

    private func open(with provider: CarMapProvider) {
        Task { openFailed = !(await provider.navigate(to: point, name: placeName, walking: walking)) }
    }
}

private struct VehicleLocation: View {
    let point: CLLocationCoordinate2D
    let placeName: String
    @State private var region: MKCoordinateRegion
    @State private var address = ""
    @State private var choosingMap = false
    @State private var openFailed = false
    private struct Pin: Identifiable { let id = "vehicle" }

    init(point: CLLocationCoordinate2D, placeName: String) {
        self.point = point
        self.placeName = placeName
        _region = State(initialValue: MKCoordinateRegion(center: point,
            span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)))
    }

    var body: some View {
        Button {
            Haptics.tap()
            choosingMap = true
        } label: {
            Map(coordinateRegion: $region, interactionModes: [], annotationItems: [Pin()]) { _ in
                MapMarker(coordinate: point, tint: Theme.accent)
            }
            .allowsHitTesting(false)
            .frame(height: 196)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("点击在地图中查看车辆位置")
        .confirmationDialog("选择地图", isPresented: $choosingMap, titleVisibility: .visible) {
            ForEach(CarMapProvider.allCases, id: \.self) { provider in
                Button(provider.name) { open(with: provider) }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("无法打开地图，请换用其他地图试试", isPresented: $openFailed) { Button("好", role: .cancel) {} }
        .task {
            address = await PlaceGeocoder.shared.resolve(lat: point.latitude, lon: point.longitude)
        }
        if !address.isEmpty {
            Button {
                Haptics.tap()
                choosingMap = true
            } label: {
                Label(address, systemImage: "mappin.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
    }

    private func open(with provider: CarMapProvider) {
        Task { openFailed = !(await provider.openLocation(at: point, name: placeName)) }
    }
}

// MARK: - 车辆

struct VehicleTabView: View {
    @EnvironmentObject private var service: CarService
    let car: Car
    @AppStorage("hideCarLocation") private var hideLocation = false
    @State private var revealed = false
    @State private var panel: ControlSheet?
    @State private var showTrip = false
    @State private var showRecords = false

    private var snapshot: CarSnapshot? { service.snapshot(for: car) }
    private var odometerDisplayText: String {
        guard let km = snapshot?.odometerKm else { return "—" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return "\(f.string(from: NSNumber(value: km)) ?? CarSnapshot.trim(km)) km"
    }
    private var supportsRemoteCharge: Bool {
        ["0", "2"].contains(car.platform) && (snapshot?.batteryPercent != nil
            || snapshot?.electricRangeKm != nil || car.raw["powerType"].text == "2")
    }

    private var coordinate: CLLocationCoordinate2D? {
        let state = service.state(for: car)
        func number(_ key: String) -> Double? {
            switch state[key] {
            case .number(let value): return value
            case .string(let value): return Double(value.trimmingCharacters(in: .whitespacesAndNewlines))
            default: return nil
            }
        }
        guard let lat = number("lat"), let lon = number("lon"), lat.isFinite, lon.isFinite,
              lat != 0 || lon != 0 else { return nil }
        let point = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        return CLLocationCoordinate2DIsValid(point) ? point : nil
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Text("车辆").font(.title.bold())
                    Spacer()
                    Text(service.displayName(for: car)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                statusCard
                positionCard
                VStack(spacing: 0) {
                    if car.platform == "1" {
                        row("行程记录", icon: "map.fill") { showTrip = true }
                            .disabled(service.busyAction != nil)
                        Divider().padding(.leading, 40)
                    }
                    if supportsRemoteCharge {
                        row("远程充电", icon: "bolt.batteryblock.fill", value: snapshot?.batteryText) { panel = .charge }
                            .disabled(service.busyAction != nil)
                        Divider().padding(.leading, 40)
                    }
                    HStack(spacing: 12) {
                        Image(systemName: "speedometer")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 24)
                        Text("总里程")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(odometerDisplayText)
                            .font(Theme.numeric(14, .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
                    Divider().padding(.leading, 40)
                    VehicleReminders(car: car, odometer: snapshot?.odometerKm)
                        .id(car.snapshotID)
                    Divider().padding(.leading, 40)
                    row("本车控车记录", icon: "clock.arrow.circlepath") { showRecords = true }
                }
                .card(padding: 10, radius: 18)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .refreshable { await service.refreshAll(for: car) }
        .onAppear {
            let args = CommandLine.arguments
            if car.platform == "1", let i = args.firstIndex(of: "-open"), args.indices.contains(i + 1), args[i + 1] == "trip" {
                showTrip = true
            }
        }
        .sheet(isPresented: $showTrip) { NavigationStack { TripRecordView(car: car) } }
        .sheet(isPresented: $showRecords) { NavigationStack { RecordsView(filterVIN: car.vin) } }
        .sheet(item: $panel) { ControlSheetHost(car: car, sheet: $0) }
    }

    private var statusCard: some View {
        let failed = service.lastRefreshFailed[car.vin] == true
        return VStack(spacing: 15) {
            HStack {
                SectionHeader(title: "离车检查", icon: "checkmark.shield")
                if failed {
                    Text("更新失败").foregroundStyle(Theme.amber).font(.caption)
                } else if let snapshot {
                    let timeText: String = {
                        guard let raw = snapshot.dataTime, !raw.isEmpty else { return snapshot.updatedLabel }
                        return raw.count >= 16 ? String(raw.dropFirst(5).prefix(11)) : raw
                    }()
                    Text(timeText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Button { Task { await service.refreshAll(for: car) } } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 28, height: 28)
                }
                .accessibilityLabel("刷新车况")
                .disabled(service.busyAction != nil)
            }
            HStack(spacing: 0) {
                status("门锁", value: snapshot?.shortLockText, attention: snapshot?.locked == false)
                Divider()
                status("发动机", value: snapshot?.engineText, attention: snapshot?.engineOn == true)
                Divider()
                status("空调", value: snapshot?.acText, attention: snapshot?.acOn == true)
            }
            if failed, let snapshot {
                Text("上次同步 \(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .card(padding: 14, radius: 18)
    }

    private func status(_ title: String, value: String?, attention: Bool) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "未知").font(.headline).foregroundStyle(attention ? Theme.amber : .primary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var positionCard: some View {
        let carName = service.displayName(for: car)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "车辆位置", icon: "location.fill")
                if hideLocation {
                    Button(revealed ? "收起" : "查看") { revealed.toggle() }.font(.subheadline)
                }
            }
            if !hideLocation || revealed {
                if let point = coordinate {
                    VehicleLocation(point: point, placeName: carName)
                        .id("\(car.snapshotID)-\(point.latitude)-\(point.longitude)")
                } else {
                    Text("暂无位置，请刷新车况").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                if !hideLocation || revealed, let point = coordinate {
                    CarDirectionsButton(point: point, placeName: carName).buttonStyle(GhostButtonStyle())
                }
                Button { panel = .findCar } label: {
                    Label(car.platform == "1" ? "鸣笛闪灯" : "远程寻车", systemImage: "lightbulb.fill")
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(service.busyAction != nil)
            }
        }
        .card(padding: 14, radius: 18)
    }

    private func row(_ title: String, icon: String, value: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { VehicleToolLabel(title: title, icon: icon, value: value) }.buttonStyle(.plain)
    }
}

private struct VehicleToolLabel: View {
    let title: String
    let icon: String
    var value: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 26)
            Text(title).font(.subheadline.weight(.medium)).fixedSize()
            Spacer(minLength: 4)
            if let value { Text(value).font(.caption).lineLimit(1).foregroundStyle(.secondary) }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }
}

// 车位和保养目标仅存主应用的私有钥匙串。输入内容不进入小组件。
private struct VehicleReminders: View {
    let car: Car
    let odometer: Double?
    @AppStorage("hideCarLocation") private var hideLocation = false
    @State private var note = ""
    @State private var target: Int?
    @State private var draft = ""
    @State private var editingNote = false
    @State private var editingMileage = false
    @State private var saveFailed = false

    private var noteKey: String { "parking.\(car.snapshotID)" }
    private var mileageKey: String { "maintenance.\(car.snapshotID)" }
    private var remaining: String {
        guard let target else { return "设置里程" }
        guard let odometer, odometer.isFinite, odometer >= 0 else { return "\(target) km" }
        if odometer >= Double(target) { return "已到保养里程" }
        return "还差 \(Int(ceil(Double(target) - odometer))) km"
    }

    var body: some View {
        Button { draft = note; editingNote = true } label: {
            VehicleToolLabel(title: "停车备注", icon: "parkingsign.circle.fill",
                             value: note.isEmpty ? "记车位" : (hideLocation ? "查看" : note))
        }
        .buttonStyle(.plain)
        .alert("停车备注", isPresented: $editingNote) {
            TextField("例如 B2 层 A 区 16 号", text: $draft)
            Button("保存") { save(String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)), for: noteKey) }
                .disabled(draft.count > 60)
            if !note.isEmpty { Button("清除", role: .destructive) { save("", for: noteKey) } }
            Button("取消", role: .cancel) {}
        }
        Divider().padding(.leading, 40)
        Button { draft = target.map(String.init) ?? ""; editingMileage = true } label: {
            VehicleToolLabel(title: "下次保养", icon: "wrench.fill", value: remaining)
        }
        .buttonStyle(.plain)
        .alert("下次保养里程（km）", isPresented: $editingMileage) {
            TextField("请输入到期总里程", text: $draft).keyboardType(.numberPad)
            Button("保存") { save(draft, for: mileageKey) }
                .disabled(!(1...9_999_999).contains(Int(draft) ?? 0))
            if target != nil { Button("清除", role: .destructive) { save("", for: mileageKey) } }
            Button("取消", role: .cancel) {}
        } message: {
            if let odometer { Text("当前总里程 \(CarSnapshot.trim(odometer)) km") }
        }
        .alert("未能保存，请重试", isPresented: $saveFailed) { Button("好", role: .cancel) {} }
        .onAppear {
            note = load(noteKey)
            target = Int(load(mileageKey))
        }
    }

    private func load(_ key: String) -> String {
        guard let data = KeychainStore.load(account: key) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private func save(_ value: String, for key: String) {
        do {
            if value.isEmpty { KeychainStore.delete(account: key) }
            else { try KeychainStore.save(Data(value.utf8), account: key) }
            if key == noteKey { note = value } else { target = Int(value) }
        } catch { saveFailed = true }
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
    #if INTERNAL_TOOLS
    @State private var showBLEKeyDiagnostic = false
    #endif
    @AppStorage(Haptics.preference) private var haptics = true
    @AppStorage("hideCarLocation") private var hideLocation = false
    @State private var confirmingLogout = false

    private var selectedSplashStyle: SplashStyle {
        SplashStyle(rawValue: splashStyleRaw) ?? .arrizo8
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("我的").font(.title.bold()).frame(maxWidth: .infinity, alignment: .leading)
                ownerProfileCard

                #if INTERNAL_TOOLS
                Button {
                    Haptics.tap()
                    showBLEKeyDiagnostic = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("蓝牙钥匙探测（临时测试）")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text("只读扫描车旁 FFF0 / CHR* 广播与车辆平台信息")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .card(padding: 14, radius: 18)
                }
                .buttonStyle(.plain)
                #endif

                VStack(spacing: 12) {
                    Toggle(isOn: $hideLocation) { Label("默认收起车辆位置", systemImage: "eye.slash.fill") }
                    Divider()
                    Toggle(isOn: $haptics) { Label("触感反馈", systemImage: "iphone.radiowaves.left.and.right") }
                }
                .font(.subheadline.weight(.medium))
                .card(padding: 16, radius: 18)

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
                        menuRow(
                            icon: "square.grid.2x2",
                            title: "桌面小组件",
                            detail: service.widgetSyncFailed ? "需重新同步" : "预览与同步"
                        )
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
                                        Text(service.displayName(for: car))
                                            .font(.system(size: 14.5, weight: .semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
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

                VStack(spacing: 10) {
                    DisclosureGroup("车模来源与授权") {
                        Text("[Ddiaz Design · Sketchfab](https://sketchfab.com/3d-models/2023-chery-arrizo-8-290t-e6b69aa7329347f4bcd431d13b7dc915)\n车漆与内饰已调色，仅供非商业演示。[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/)")
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)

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
        #if INTERNAL_TOOLS
        .sheet(isPresented: $showBLEKeyDiagnostic) {
            NavigationStack {
                BLEKeyDiagnosticView(car: activeCar)
            }
        }
        #endif
        .fullScreenCover(isPresented: $showSplashPreview) {
            CherySplashView(style: selectedSplashStyle, allowHoldFlag: false) {
                showSplashPreview = false
            }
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
        return "暂无街道信息"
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
                Text("暂无控车记录").foregroundStyle(.secondary)
            }
            ForEach(tickets, id: \.identityKey) { ticket in
                PendingTicketRow(ticket: ticket, receipt: service.receipts[ticket.identityKey])
            }
        }
        .navigationTitle("控车记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        }
    }
}
