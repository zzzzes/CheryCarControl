import BackgroundTasks
import Foundation
import CheryVehicleSDK
import WidgetKit

extension CommandTicket {
    /// 同一条指令的稳定标识，用于 SwiftUI 列表与回执索引。
    var identityKey: String { "\(platform)|\(vin)|\(seq)|\(action)" }
}

struct CommandOutcome: Equatable {
    let succeeded: Bool
    let message: String
}

struct Car: Identifiable, Equatable, Hashable {
    let raw: JSON
    let vin: String
    let name: String
    let plate: String
    let platform: String

    var id: String { vin }

    /// 写入 App Group / 深链用的短标识，只暴露 VIN 后六位。
    var snapshotID: String { String(vin.suffix(6)) }

    static func == (lhs: Car, rhs: Car) -> Bool { lhs.vin == rhs.vin }
    func hash(into hasher: inout Hasher) { hasher.combine(vin) }

    var protocolName: String {
        switch platform {
        case "0": return "ntsp"
        case "1": return "dtsp"
        case "2": return "stsp"
        default: return "ntsp"
        }
    }

    var platformName: String {
        switch platform {
        case "0": return "NTSP"
        case "1": return "DTSP"
        case "2": return "STSP"
        default: return "平台 \(platform)"
        }
    }

    var maskedVIN: String {
        vin.count > 6 ? "••" + vin.suffix(6) : vin
    }

    var maskedPlate: String {
        guard plate.count > 2 else { return plate }
        return String(plate.prefix(2)) + String(repeating: "•", count: plate.count - 2)
    }

    init?(json: JSON) {
        let vin = json["vin"].text
        guard vin.count == 17 else { return nil }
        self.raw = json
        self.vin = vin
        let name = json["vehicleName"].text
        self.name = name.isEmpty ? "我的奇瑞" : name
        self.plate = json["plateNumber"].text
        self.platform = json["platform"].text
    }
}

struct Notice: Equatable, Identifiable {
    enum Level { case info, warn, error }
    let id = UUID()
    let level: Level
    let text: String

    static func info(_ t: String) -> Notice { .init(level: .info, text: t) }
    static func warn(_ t: String) -> Notice { .init(level: .warn, text: t) }
    static func error(_ t: String) -> Notice { .init(level: .error, text: t) }
}

enum WidgetBridge {
    static func reload() { WidgetCenter.shared.reloadAllTimelines() }
}

@MainActor
final class CarService: ObservableObject {
    enum Phase: Equatable { case starting, loggedOut, loggedIn }

    @Published private(set) var phase: Phase = .starting
    @Published private(set) var cars: [Car] = []
    @Published private(set) var states: [String: JSON] = [:]
    @Published private(set) var stateTimes: [String: Date] = [:]
    @Published private(set) var healths: [String: JSON] = [:]
    @Published private(set) var permissionsMap: [String: JSON] = [:]
    @Published private(set) var featuresMap: [String: JSON] = [:]
    @Published private(set) var snapshots: [String: CarSnapshot]
    @Published private(set) var pending: [CommandTicket] = []
    @Published private(set) var receipts: [String: String] = [:]
    @Published private(set) var busyAction: String?
    @Published var notice: Notice? { didSet { scheduleNoticeClear() } }
    @Published private(set) var demo = false
    @Published var deepLink: Car?

    private var demoStates: [String: [String: JSON]] = [:]
    private var demoSeq = 0
    private var noticeToken = UUID()

    /// 唯一 CheryClient 实例，所有真实网络调用串行化。
    let client: CheryClient
    private let sessionAccount = "session"

    static let backgroundTaskID = "com.example.CheryCarDemo.refresh"

    init() {
        do {
            // beforeSubmit 在控制请求离开进程前调用，写盘失败会阻止发送。
            client = try CheryClient(config: try Config.bundled()) { ticket in
                try TicketStore.shared.save(ticket)
            }
        } catch {
            fatalError("协议配置加载失败，检查 CheryVehicleSDK 资源是否打包: \(error)")
        }
        pending = TicketStore.shared.all()
        snapshots = SnapshotStore.load()
        if CommandLine.arguments.contains("-demo") {
            startDemo(openFirst: CommandLine.arguments.contains("-detail"))
        } else {
            Task { await restore() }
        }
    }

    // MARK: - 按车读取（彻底避免多车状态串台）

    func state(for car: Car) -> JSON { states[car.vin] ?? .null }
    func health(for car: Car) -> JSON { healths[car.vin] ?? .null }
    func permissions(for car: Car) -> JSON { permissionsMap[car.vin] ?? .null }
    func features(for car: Car) -> JSON { featuresMap[car.vin] ?? .null }
    func snapshot(for car: Car) -> CarSnapshot? { snapshots[car.snapshotID] }
    func pendingTickets(for car: Car) -> [CommandTicket] {
        pending.filter { $0.vin == car.vin }
    }

    /// 提示条自动消失，避免长期遮挡底部内容。
    private func scheduleNoticeClear() {
        let token = UUID()
        noticeToken = token
        guard notice != nil else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, self.noticeToken == token else { return }
            self.notice = nil
        }
    }

    // MARK: - 离线演示

    /// 合成数据，仅供查看界面与状态流转，不登录、不联网、不下发任何车辆请求。
    func startDemo(openFirst: Bool = false) {
        demo = true
        phase = .loggedIn
        cars = DemoData.cars
        demoStates = [:]
        for car in cars {
            let initial = DemoData.initialState(for: car)
            demoStates[car.vin] = initial
            applyState(.object(initial), for: car)
            let perms = DemoData.permissions(for: car)
            permissionsMap[car.vin] = perms
            featuresMap[car.vin] = Self.parseFeatures(for: car, permissions: perms)
        }
        notice = .warn("离线演示模式：所有数据为本地模拟，未联网")
        if openFirst { deepLink = cars.first }
    }

    func clearDeepLink() { deepLink = nil }

    // MARK: - 会话

    private func restore() async {
        defer { if phase == .starting { phase = .loggedOut } }
        guard let data = KeychainStore.load(account: sessionAccount),
              let session = try? JSONDecoder().decode(Session.self, from: data)
        else { return }
        do {
            try await client.importSession(session)
            phase = .loggedIn
            await loadCars()
        } catch {
            phase = .loggedOut
        }
    }

    private func persistSession() async throws {
        let session = await client.exportSession()
        let data = try JSONEncoder().encode(session)
        try KeychainStore.save(data, account: sessionAccount)
    }

    func logout() {
        forceLogout(reason: "已清除本机会话", level: .info)
    }

    private func forceLogout(reason: String, level: Notice.Level) {
        demo = false
        deepLink = nil
        demoStates = [:]
        KeychainStore.delete(account: sessionAccount)
        Task { try? await client.clearSession() }
        cars = []
        states = [:]
        stateTimes = [:]
        healths = [:]
        permissionsMap = [:]
        featuresMap = [:]
        phase = .loggedOut
        notice = Notice(level: level, text: reason)
    }

    // MARK: - 登录

    func login(phone: String, password: String) async {
        if demo { startDemo(); return }
        await perform("登录") {
            try await self.client.login(phone: phone, password: password)
            try await self.persistSession()
            self.phase = .loggedIn
            try await self.fetchCars()
        }
    }

    func sendSMS(phone: String, slider: SliderSession) async {
        if demo { return }
        await perform("发送验证码") {
            _ = try await self.client.sendSMSCode(phone: phone, slider: slider)
            self.notice = .info("验证码已发送，请查看短信")
        }
    }

    func loginSMS(phone: String, code: String) async {
        if demo { startDemo(); return }
        await perform("验证码登录") {
            try await self.client.loginSMS(phone: phone, code: code)
            try await self.persistSession()
            self.phase = .loggedIn
            try await self.fetchCars()
        }
    }

    // MARK: - 车辆

    func loadCars() async {
        guard phase == .loggedIn else { return }
        if demo { cars = DemoData.cars; return }
        await perform("读取车辆") { try await self.fetchCars() }
    }

    private func fetchCars() async throws {
        let raw = try await client.vehicles()
        cars = raw.compactMap(Car.init)
        if cars.isEmpty { notice = .warn("账号下没有可用车辆") }
    }

    /// 详情页进入 / 下拉刷新：车况 + 能力，顺带刷新小组件快照。
    func refreshAll(for car: Car) async {
        await loadState(for: car)
        await loadCapabilities(for: car)
    }

    /// 车库下拉刷新，以及后台刷新任务入口。
    func refreshAll() async {
        for car in cars { await refreshAll(for: car) }
    }

    func loadState(for car: Car) async {
        if demo {
            let current = demoStates[car.vin] ?? DemoData.initialState(for: car)
            demoStates[car.vin] = current
            applyState(.object(current), for: car)
            return
        }
        await perform("刷新车况") {
            let value = try await self.client.state(vin: car.vin)
            guard value.object != nil else { throw CheryError.protocolError }
            self.applyState(value, for: car)
        }
    }

    private func applyState(_ value: JSON, for car: Car) {
        let now = Date()
        states[car.vin] = value
        stateTimes[car.vin] = now
        let normalizedHealth = (try? VehicleHealth.normalize(value, protocolName: car.protocolName)) ?? .null
        healths[car.vin] = normalizedHealth
        let snapshot = CarSnapshot.make(car: car, state: value, health: normalizedHealth, fetchedAt: now, demo: demo)
        do {
            snapshots = try SnapshotStore.merge(snapshot)
            WidgetBridge.reload()
        } catch {
            snapshots[car.snapshotID] = snapshot
            notice = .warn("小组件快照写入失败：\(error.localizedDescription)")
        }
    }

    func loadCapabilities(for car: Car) async {
        if demo {
            let perms = DemoData.permissions(for: car)
            permissionsMap[car.vin] = perms
            featuresMap[car.vin] = Self.parseFeatures(for: car, permissions: perms)
            return
        }
        await perform("读取权限") {
            let perms = try await self.client.permissions(vin: car.vin)
            self.permissionsMap[car.vin] = perms
            self.featuresMap[car.vin] = Self.parseFeatures(for: car, permissions: perms)
        }
    }

    private static func parseFeatures(for car: Car, permissions: JSON) -> JSON {
        guard car.platform == "2" else {
            return (try? VehicleCapabilities.cheryFeatures(car.raw, permissions: permissions)) ?? .null
        }
        return VehicleCapabilities.stspControls(permissions)
    }

    // MARK: - 深链（小组件 → 车辆）

    func open(_ url: URL) {
        guard url.scheme == "cherycar", url.host == "car" else { return }
        let id = url.pathComponents.dropFirst().first ?? ""
        guard phase == .loggedIn else { notice = .info("请先登录后再从小组件打开车辆"); return }
        guard let car = cars.first(where: { $0.snapshotID == id }) else {
            notice = .warn("小组件指向的车辆不在当前账号下")
            return
        }
        deepLink = car
    }

    // MARK: - 后台刷新（给小组件续命）

    func scheduleBackgroundRefresh() {
        guard !demo, phase == .loggedIn else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { /* 模拟器不支持 BGTaskScheduler，真机按系统策略调度。 */ }
    }

    // MARK: - 车控

    @discardableResult
    func lock(_ car: Car) async -> CommandOutcome {
        await submit("锁车", actionKey: "lock", params: ["lockType": .string("0")], car: car) {
            try await self.client.lock(vin: car.vin)
        }
    }

    /// 解锁属于实验入口，必须显式打开 allowUnverified。
    @discardableResult
    func unlock(_ car: Car) async -> CommandOutcome {
        await submit("解锁", actionKey: "unlock", params: ["lockType": .string("1")], car: car) {
            try await self.client.unlock(vin: car.vin, allowUnverified: true)
        }
    }

    @discardableResult
    func startEngine(_ car: Car, minutes: Int = 10) async -> CommandOutcome {
        await submit("启动发动机", actionKey: "engine", params: ["controlType": .string("1"), "times": .number(Double(minutes))], car: car) {
            try await self.client.startEngine(minutes: minutes, vin: car.vin)
        }
    }

    /// 熄火属于实验入口，必须显式 allowUnverified。
    @discardableResult
    func stopEngine(_ car: Car) async -> CommandOutcome {
        await submit("熄火", actionKey: "engine", params: ["controlType": .string("0")], car: car) {
            try await self.client.stopEngine(vin: car.vin, allowUnverified: true)
        }
    }

    /// 通用命名控制入口。参数已由调用方按清单校验，这里显式打开 allowUnverified。
    @discardableResult
    func sendControl(action: String, label: String, params: [String: JSON], car: Car) async -> CommandOutcome {
        await submit(label, actionKey: action, params: params, car: car) {
            try await self.client.submitUnverified(
                action: action, params: params, vin: car.vin, allowUnverified: true)
        }
    }

    @discardableResult
    private func submit(
        _ label: String,
        actionKey: String,
        params: [String: JSON],
        car: Car,
        _ operation: @escaping () async throws -> CommandTicket
    ) async -> CommandOutcome {
        if demo {
            return await demoSubmit(label, actionKey: actionKey, params: params, car: car)
        }
        guard busyAction == nil else {
            let msg = "上一个操作还没结束"
            notice = .warn(msg)
            return CommandOutcome(succeeded: false, message: msg)
        }
        busyAction = label
        var outcome = CommandOutcome(succeeded: false, message: "已提交")
        do {
            let ticket = try await operation()
            upsert(ticket)
            notice = .info("\(label)已受理，正在等待回执…")
            let result = try await self.client.waitForCommand(ticket, timeout: 45, interval: 3)
            apply(result, to: ticket)
            let ok = result.status == "success"
            outcome = CommandOutcome(succeeded: ok, message: Self.describe(result))
            if ok { Haptics.success() } else { Haptics.failure() }
        } catch let error as CheryError {
            handle(error)
            outcome = CommandOutcome(succeeded: false, message: Self.message(for: error))
            Haptics.failure()
        } catch {
            notice = .error(error.localizedDescription)
            outcome = CommandOutcome(succeeded: false, message: error.localizedDescription)
            Haptics.failure()
        }
        busyAction = nil
        await refreshStateQuietly(car)
        return outcome
    }

    private func refreshStateQuietly(_ car: Car) async {
        if demo {
            let current = demoStates[car.vin] ?? DemoData.initialState(for: car)
            applyState(.object(current), for: car)
            return
        }
        guard let value = try? await client.state(vin: car.vin), value.object != nil else { return }
        applyState(value, for: car)
    }

    /// 离线演示票据与状态联动：让 3D 车模与界面状态真实响应操作。
    private func demoSubmit(_ label: String, actionKey: String, params: [String: JSON], car: Car) async -> CommandOutcome {
        guard busyAction == nil else {
            let msg = "上一个操作还没结束"
            notice = .warn(msg)
            return CommandOutcome(succeeded: false, message: msg)
        }
        busyAction = label
        demoSeq += 1
        let ticket = CommandTicket(
            vin: car.vin, seq: "DEMO-\(demoSeq)", action: label,
            platform: Int(car.platform) ?? 0)
        upsert(ticket)
        notice = .info("\(label)已受理，正在等待回执…")
        try? await Task.sleep(for: .milliseconds(750))

        var updated = demoStates[car.vin] ?? DemoData.initialState(for: car)
        switch actionKey {
        case "lock":
            updated["doorLock"] = .string(params["lockType"]?.text == "1" ? "1" : "0")
        case "unlock":
            updated["doorLock"] = .string("1")
        case "engine":
            updated["engineState"] = .string(params["controlType"]?.text == "1" ? "1" : "0")
        case "air":
            if car.platform != "2", let ctrl = params["airControlType"]?.text {
                // NTSP 空调：0 开 / 1 关
                updated["airState"] = .string(ctrl == "1" ? "0" : "1")
            }
        default:
            break
        }
        demoStates[car.vin] = updated

        apply(CommandResult("success", "5"), to: ticket)
        Haptics.success()
        busyAction = nil
        await refreshStateQuietly(car)
        return CommandOutcome(succeeded: true, message: "执行成功（离线演示）")
    }

    func query(_ ticket: CommandTicket) async {
        if demo {
            apply(CommandResult("success", "5"), to: ticket)
            return
        }
        await perform("查询回执") {
            let result = try await self.client.commandResult(ticket)
            self.apply(result, to: ticket)
        }
    }

    func forget(_ ticket: CommandTicket) {
        TicketStore.shared.remove(ticket)
        pending.removeAll { $0.identityKey == ticket.identityKey }
        receipts[ticket.identityKey] = nil
    }

    // MARK: - 回执

    private func upsert(_ ticket: CommandTicket) {
        if let index = pending.firstIndex(where: { $0.identityKey == ticket.identityKey }) {
            pending[index] = ticket
        } else {
            pending.append(ticket)
            if pending.count > 30 { pending.removeFirst(pending.count - 30) }
        }
    }

    private func apply(_ result: CommandResult, to ticket: CommandTicket) {
        receipts[ticket.identityKey] = Self.describe(result)
        if result.status == "success" || result.status == "failed" {
            notice = result.status == "success"
                ? .info("\(ticket.action)：执行成功")
                : .error("\(ticket.action)：车辆返回失败，请查看指令记录")
        }
    }

    static func describe(_ result: CommandResult) -> String {
        switch result.status {
        case "success": return "执行成功"
        case "failed":
            return result.message.isEmpty
                ? "车辆返回失败（\(result.result)）"
                : "车辆返回失败：\(result.message)"
        case "intermediate": return "执行中，稍后在指令记录里查询"
        default: return "已受理，等待中"
        }
    }

    // MARK: - 错误

    private func handle(_ error: CheryError) {
        switch error {
        case .authentication:
            forceLogout(reason: "登录状态已失效，请重新登录", level: .warn)
        case .uncertain(let ticket):
            upsert(ticket)
            notice = .warn("网络中断，结果未知。票据已保存，请稍后查询，不要重复发送。")
        case .timeout(let ticket):
            upsert(ticket)
            notice = .warn("等待回执超时，已保留票据，请稍后查询。")
        default:
            notice = .error(Self.message(for: error))
        }
    }

    static func message(for error: CheryError) -> String {
        switch error {
        case .invalidInput: return "参数输入不合法"
        case .authentication: return "登录已失效，请重新登录"
        case .protocolError: return "服务端返回无法识别"
        case .transport: return "网络请求失败"
        case .http(let code): return "HTTP \(code)"
        case .business(let code): return "车辆服务拒绝：\(code)"
        case .unsupported: return "该车辆平台或动作暂不支持"
        case .busy: return "上一个操作还没结束"
        case .uncertain: return "结果未知，已保留票据"
        case .timeout: return "回执超时，已保留票据"
        }
    }

    // MARK: - 通用执行包装

    private func perform(_ label: String, _ body: @escaping () async throws -> Void) async {
        guard busyAction == nil else { notice = .warn("上一个操作还没结束"); return }
        busyAction = label
        defer { busyAction = nil }
        do { try await body() }
        catch let error as CheryError { handle(error) }
        catch { notice = .error(error.localizedDescription) }
    }
}

// MARK: - 快照构造（把 SDK 的 JSON 压成小组件能读的最小结构）

extension CarSnapshot {
    static func make(car: Car, state: JSON, health: JSON, fetchedAt: Date, demo: Bool) -> CarSnapshot {
        func number(_ key: String) -> Double? {
            switch state[key] {
            case .string(let s): return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
            case .number(let n): return n.isFinite ? n : nil
            default: return nil
            }
        }
        func code(_ key: String) -> String? {
            let text = state[key].text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty || text == "null" || text == "0xFFFF" ? nil : text
        }
        func flag(_ key: String, on: String, off: String) -> Bool? {
            code(key).flatMap { $0 == on ? true : $0 == off ? false : nil }
        }

        // STSP 的空调原码语义未确认，保持 nil 不猜。
        let ac: Bool? = car.platform == "2" ? nil : flag("airState", on: "0", off: "1")
        let energy = state.energy

        var tyres: [Double]? = nil
        var tyreWarning: Bool? = nil
        if let list = health["tyres"].array, list.count == 4 {
            let kpa = list.map { entry -> Double? in
                if case .number(let n) = entry["pressure_kpa"] { return n }
                return nil
            }
            tyres = kpa.allSatisfy { $0 != nil } ? kpa.compactMap { $0 } : nil
            if case .bool(let warning) = health["tyre_warning"] { tyreWarning = warning }
        }

        return CarSnapshot(
            id: car.snapshotID,
            name: car.name,
            plate: car.maskedPlate,
            platform: car.platform,
            locked: flag("doorLock", on: "0", off: "1"),
            engineOn: flag("engineState", on: "1", off: "0"),
            acOn: ac,
            odometerKm: number("odometer"),
            fuelPercent: number("oilSurplus"),
            batteryPercent: energy.batteryPercent ?? number("electricitySurplus"),
            rangeKm: number("mileageSurplus"),
            electricRangeKm: energy.electricRange,
            tyreWarning: tyreWarning,
            tyrePressureKpa: tyres,
            dataTime: code("time"),
            fetchedAt: fetchedAt,
            demo: demo)
    }
}
