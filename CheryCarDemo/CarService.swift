import BackgroundTasks
import CryptoKit
import Foundation
import LocalAuthentication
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

/// DTSP 行程记录三个只读查询的结果；服务端原始 JSON 原样保留，单位不做推测。
struct TripRecordData: Equatable {
    var settings: JSON?
    var summary: JSON?
    var detail: JSON?
    var settingsError: String?
    var summaryError: String?
    var detailError: String?
}

struct Car: Identifiable, Equatable, Hashable {
    let raw: JSON
    let vin: String
    let name: String
    let plate: String
    let platform: String

    var id: String { vin }

    /// 同车跨启动稳定，避免 VIN 尾号冲突。演示和实车的标识互不通用。
    let snapshotID: String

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
        self.init(json: json, demo: false)
    }

    fileprivate init?(json: JSON, demo: Bool) {
        let vin = json["vin"].text
        guard vin.count == 17 else { return nil }
        let identity = (demo ? "demo/" : "car/") + vin.uppercased()
        self.snapshotID = SHA256.hash(data: Data(identity.utf8)).prefix(16)
            .map { String(format: "%02x", $0) }.joined()
        self.raw = json
        self.vin = vin
        self.name = Self.friendlyName(from: json)
        self.plate = json["plateNumber"].text
        self.platform = json["platform"].text
    }

    /// 优先使用中文车系/昵称；若奇瑞云端仅返回工厂代号（如 `M1E_SQRF4J16C_730DHB_...`），
    /// 自动映射为可读中文车型名（保留原始字段在 `raw["vehicleName"]` 供诊断查看）。
    private static func friendlyName(from json: JSON) -> String {
        let rawName = json["vehicleName"].text.trimmingCharacters(in: .whitespacesAndNewlines)
        let upperRaw = rawName.uppercased()

        // 先尝试云端可能附带的中文昵称/车系名
        for key in ["nickName", "carName", "seriesName", "vehicleSeriesName", "modelName"] {
            let candidate = json[key].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty, candidate.range(of: #"[\u4e00-\u9fff]"#, options: .regularExpression) != nil {
                return candidate
            }
        }

        if VehicleVisualStore.isArrizo8(rawName) && rawName.range(of: #"[\u4e00-\u9fff]"#, options: .regularExpression) == nil {
            if upperRaw.contains("F4J16") || upperRaw.contains("1.6T") {
                return "艾瑞泽 8 1.6T"
            }
            if upperRaw.contains("F4J20") || upperRaw.contains("2.0T") {
                return "艾瑞泽 8 2.0T"
            }
            return "艾瑞泽 8"
        }

        return rawName.isEmpty ? "我的奇瑞" : rawName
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
    static func reload() { WidgetCenter.shared.reloadTimelines(ofKind: SnapshotStore.widgetKind) }
}

/// 透明转发 HTTP 请求，仅在内存中保留最近一次非成功响应的业务码与服务端原话（绝不记录 Token/VIN 或落盘），
/// 用于把云端返回的中文拒绝原因准确展示给车主。
private final class ServerMessageTransport: HTTPTransport, @unchecked Sendable {
    private let base = URLSessionTransport()
    private let lock = NSLock()
    private var lastCode = ""
    private var lastMessage = ""
    private var lastHTTPStatus = 0
    private var lastHTTPMessage = ""

    func clear() {
        lock.lock()
        lastCode = ""
        lastMessage = ""
        lastHTTPStatus = 0
        lastHTTPMessage = ""
        lock.unlock()
    }

    func serverMessage(for code: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !lastMessage.isEmpty, lastCode == code else { return nil }
        return lastMessage
    }

    func httpMessage(for status: Int) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !lastHTTPMessage.isEmpty, lastHTTPStatus == status else { return nil }
        return lastHTTPMessage
    }

    func request(
        method: String,
        url: URL,
        headers: [String: String],
        body: String?,
        timeout: TimeInterval
    ) async throws -> HTTPResponse {
        let response = try await base.request(method: method, url: url, headers: headers, body: body, timeout: timeout)
        if let parsed = try? JSON.parse(response.body), parsed.object != nil {
            let code = [parsed["resultCode"].text, parsed["status"].text, parsed["code"].text]
                .first { !$0.isEmpty } ?? ""
            let msg = [
                parsed["resultMessage"].text,
                parsed["message"].text,
                parsed["msg"].text,
                parsed["resultMsg"].text,
                parsed["error_description"].text,
            ]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
            if !code.isEmpty, !["200", "0", "000000", "A00079"].contains(code), !msg.isEmpty {
                lock.lock()
                lastCode = code
                lastMessage = msg
                lock.unlock()
            }
            if !(200..<300).contains(response.status), !msg.isEmpty {
                lock.lock()
                lastHTTPStatus = response.status
                lastHTTPMessage = msg
                lock.unlock()
            }
        }
        return response
    }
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
    @Published private(set) var tripRecords: [String: TripRecordData] = [:]
    @Published private(set) var snapshots: [String: CarSnapshot] = [:]
    @Published private(set) var widgetSyncFailed = false
    @Published private(set) var customNames: [String: String] = [:]
    @Published private(set) var pending: [CommandTicket] = []
    @Published private(set) var receipts: [String: String] = [:]
    @Published private(set) var busyAction: String?
    @Published var notice: Notice? { didSet { scheduleNoticeClear() } }
    @Published private(set) var demo = false
    @Published var deepLink: Car?
    @Published private(set) var lastRefreshFailed: [String: Bool] = [:]
    @Published private(set) var hasControlCredential = false
    @Published private(set) var lastRawVehicleCount: Int?
    @Published private(set) var lastLoadCarsError: String?

    private var demoStates: [String: [String: JSON]] = [:]
    private var demoSeq = 0
    private var noticeToken = UUID()
    private var lastAutoRefresh: Date?
    private var pendingDeepLinkID: String?
    private var restoreTask: Task<Void, Never>?
    private var clearSessionTask: Task<Void, Never>?
    private var sessionID = UUID()
    private var stateRequests: [String: UUID] = [:]
    private var restoringSnapshots = false

    /// 唯一 CheryClient 实例，所有真实网络调用串行化。
    let client: CheryClient
    private let transport = ServerMessageTransport()
    private let sessionAccount = "session"

    static let backgroundTaskID = "com.example.CheryCarDemo.refresh"

    /// SDK 审计白名单内的 12 条 NTSP 只读查询路由（均不下发车控指令）。
    static let ntspReadRoutes: [(path: String, label: String)] = [
        ("/asd/v1/rt/data", "实时车况 (rt/data)"),
        ("/asd/v1/vehicle/location", "车辆位置 (location)"),
        ("/asd/v1/vehicle/charge", "充电状态与计划 (charge)"),
        ("/asd/v1/vehicle/inspection", "车况体检 (inspection)"),
        ("/asd/v1/vehicle/drive/record/last", "最近行程摘要 (drive/last)"),
        ("/asd/v1/vehicle/drive/record/last/detail", "最近行程详情 (drive/last/detail)"),
        ("/asd/v1/vehicle/drive/record/state", "行程记录开关 (drive/state)"),
        ("/asd/v1/vehicle/drive/record", "行程记录列表 (drive/record)"),
        ("/asd/v1/vehicle/drive/record/day", "按日行程汇总 (drive/day)"),
        ("/asd/v1/vehicle/travel", "出行信息 (travel)"),
        ("/asd/v1/vehicle/theft", "防盗告警 (theft)"),
        ("/asd/v1/baseData/vehicle/permissions", "权限清单 (permissions)"),
    ]

    init() {
        do {
            // beforeSubmit 在控制请求离开进程前调用，写盘失败会阻止发送。
            client = try CheryClient(config: try Config.bundled(), transport: transport) { ticket in
                try TicketStore.shared.save(ticket)
            }
        } catch {
            fatalError("协议配置加载失败，检查 CheryVehicleSDK 资源是否打包: \(error)")
        }
        if CommandLine.arguments.contains("-demo") {
            startDemo(openFirst: CommandLine.arguments.contains("-detail"))
        } else {
            restoreTask = Task { await restore() }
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
        resetVehicleData()
        pendingDeepLinkID = nil
        demo = true
        phase = .loggedIn
        cars = DemoData.cars.compactMap { Car(json: $0.raw, demo: true) }
        for car in cars {
            let initial = DemoData.initialState(for: car)
            demoStates[car.vin] = initial
            applyState(.object(initial), for: car)
            let perms = DemoData.permissions(for: car)
            permissionsMap[car.vin] = perms
            featuresMap[car.vin] = Self.parseFeatures(for: car, permissions: perms)
        }
        notice = .warn("离线演示，使用模拟车况")
        if openFirst { deepLink = cars.first }
    }

    func clearDeepLink() { deepLink = nil }

    // MARK: - 会话

    private func restore() async {
        guard phase == .starting, !demo else { return }
        let current = sessionID
        guard let data = KeychainStore.load(account: sessionAccount),
              let session = try? JSONDecoder().decode(Session.self, from: data)
        else {
            publishSnapshots()
            phase = .loggedOut
            return
        }
        do {
            try await client.importSession(session)
            guard current == sessionID else { return }
            restoringSnapshots = true
            phase = .loggedIn
            await loadCars()
        } catch {
            guard current == sessionID else { return }
            publishSnapshots()
            phase = .loggedOut
        }
    }

    private func persistSession() async throws {
        let current = sessionID
        let session = await client.exportSession()
        guard current == sessionID, !demo else { throw CancellationError() }
        let data = try JSONEncoder().encode(session)
        try KeychainStore.save(data, account: sessionAccount)
    }

    /// 令牌在 SDK 内部自动刷新或换票后同步回写 Keychain，防止冷启动重复换票或丢登录态。
    private func persistSessionQuietly() async {
        guard !demo, phase == .loggedIn else { return }
        try? await persistSession()
    }

    func logout() {
        forceLogout(reason: "已清除本机会话", level: .info)
    }

    private func resetVehicleData() {
        sessionID = UUID()
        stateRequests = [:]
        restoringSnapshots = false
        snapshots = [:]
        widgetSyncFailed = false
        customNames = [:]
        deepLink = nil
        demoStates = [:]
        lastAutoRefresh = nil
        lastRefreshFailed = [:]
        hasControlCredential = false
        lastRawVehicleCount = nil
        lastLoadCarsError = nil
        cars = []
        states = [:]
        stateTimes = [:]
        healths = [:]
        permissionsMap = [:]
        featuresMap = [:]
        tripRecords = [:]
        pending = []
        receipts = [:]
    }

    private func forceLogout(reason: String, level: Notice.Level) {
        resetVehicleData()
        pendingDeepLinkID = nil
        var message = Notice(level: level, text: reason)
        if !demo {
            let deleted = KeychainStore.delete(account: sessionAccount)
            clearSessionTask = Task { try? await client.clearSession() }
            publishSnapshots()
            if !deleted {
                message = .warn("本机登录信息未清除，请解锁后重试")
            } else if widgetSyncFailed {
                message = .warn("小组件车况未能清除，请解锁后重新打开应用")
            }
        }
        demo = false
        phase = .loggedOut
        notice = message
    }

    /// 设置仅保存在内存中的车控安全密码（`x-Rc-Pwd`），绝不落盘或写入 Keychain。
    func setControlCredential(_ value: String) async {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if demo {
            hasControlCredential = !trimmed.isEmpty
            notice = .info(trimmed.isEmpty ? "已清空演示车控密码" : "已设置内存态车控密码（仅本次会话有效）")
            return
        }
        do {
            try await client.setControlCredential(trimmed)
            hasControlCredential = !trimmed.isEmpty
            notice = .info(trimmed.isEmpty ? "已清空内存态车控密码" : "已设置内存态车控密码（不落盘）")
        } catch {
            notice = .error(errorText(error))
        }
    }

    /// NTSP 只读查询路由（SDK `Routes.read`），仅拉取原始车况/配置 JSON，不下发车控指令。
    func queryNtspRead(car: Car, path: String) async -> Result<JSON, Error> {
        if demo {
            return .success(state(for: car))
        }
        guard car.platform == "0" else {
            return .failure(CheryError.unsupported)
        }
        guard busyAction == nil else {
            return .failure(CheryError.busy)
        }
        busyAction = "只读查询"
        defer { busyAction = nil }
        do {
            let value = try await client.query(path: path, vin: car.vin)
            await persistSessionQuietly()
            return .success(value)
        } catch {
            return .failure(error)
        }
    }

    // MARK: - 登录

    private func beginLogin() async -> UUID? {
        let current = sessionID
        await clearSessionTask?.value
        guard current == sessionID, !demo, phase == .loggedOut, busyAction == nil else { return nil }
        resetVehicleData()
        return sessionID
    }

    private func finishLogin(_ current: UUID) async throws {
        guard current == sessionID, !demo else { throw CancellationError() }
        // 新登录先清除共享项，再保存新会话。只在恢复原会话时读取已有快照。
        publishSnapshots()
        try await persistSession()
        guard current == sessionID else { throw CancellationError() }
        phase = .loggedIn
        do {
            try await fetchCars()
        } catch {
            lastLoadCarsError = errorText(error)
            throw error
        }
    }

    func login(phone: String, password: String) async {
        if demo { startDemo(); return }
        guard let current = await beginLogin() else { return }
        await perform("登录") {
            try await self.client.login(phone: phone, password: password)
            try await self.finishLogin(current)
        }
    }

    @discardableResult
    func sendSMS(phone: String, slider: SliderSession) async -> Bool {
        if demo { return false }
        return await perform("发送验证码") {
            _ = try await self.client.sendSMSCode(phone: phone, slider: slider)
            self.notice = .info("验证码已发送，请查看短信")
        }
    }

    func loginSMS(phone: String, code: String) async {
        if demo { startDemo(); return }
        guard let current = await beginLogin() else { return }
        await perform("验证码登录") {
            try await self.client.loginSMS(phone: phone, code: code)
            try await self.finishLogin(current)
        }
    }

    // MARK: - 车辆

    func loadCars() async {
        guard phase == .loggedIn, !demo else { return }
        lastLoadCarsError = nil
        let ok = await perform("读取车辆") { try await self.fetchCars() }
        if !ok {
            lastLoadCarsError = notice?.text ?? "读取车辆列表失败，请重试"
        }
    }

    private func fetchCars() async throws {
        let current = sessionID
        let raw = try await client.vehicles()
        guard current == sessionID, !demo, phase == .loggedIn else { throw CancellationError() }
        lastRawVehicleCount = raw.count
        lastLoadCarsError = nil
        cars = raw.compactMap(Car.init)
        let vins = Set(cars.map(\.vin))
        states = states.filter { vins.contains($0.key) }
        stateTimes = stateTimes.filter { vins.contains($0.key) }
        stateRequests = stateRequests.filter { vins.contains($0.key) }
        lastRefreshFailed = lastRefreshFailed.filter { vins.contains($0.key) }
        customNames = customNames.filter { vins.contains($0.key) }
        healths = healths.filter { vins.contains($0.key) }
        permissionsMap = permissionsMap.filter { vins.contains($0.key) }
        featuresMap = featuresMap.filter { vins.contains($0.key) }
        tripRecords = tripRecords.filter { vins.contains($0.key) }
        pending = TicketStore.shared.all().filter { vins.contains($0.vin) }
        if let deepLink, !vins.contains(deepLink.vin) { self.deepLink = nil }

        var previous = snapshots
        if restoringSnapshots {
            restoringSnapshots = false
            do { previous = try SnapshotStore.load() }
            catch { widgetSyncFailed = true }
        }
        var retained: [String: CarSnapshot] = [:]
        for car in cars {
            guard var snapshot = previous[car.snapshotID], !snapshot.demo else { continue }
            snapshot.name = widgetName(for: car)
            retained[car.snapshotID] = snapshot
        }
        snapshots = retained
        if previous != retained || widgetSyncFailed || cars.isEmpty { publishSnapshots() }
        if cars.isEmpty { notice = .warn("账号下没有可用车辆") }
        consumePendingDeepLinkIfReady()
    }

    private func isCurrent(_ car: Car) -> Bool {
        phase == .loggedIn && cars.contains { $0.snapshotID == car.snapshotID && $0.vin == car.vin }
    }

    /// 详情页进入 / 下拉刷新：车况 + 能力，顺带刷新小组件快照。
    func refreshAll(for car: Car) async {
        let current = sessionID
        await loadState(for: car)
        guard current == sessionID, isCurrent(car), !Task.isCancelled else { return }
        await loadCapabilities(for: car)
    }

    /// 车库下拉刷新，先核对仍绑定的车辆。
    func refreshAll() async {
        let current = sessionID
        if !demo {
            guard phase == .loggedIn, await perform("读取车辆", { try await self.fetchCars() }) else { return }
        }
        for car in cars {
            guard current == sessionID, !Task.isCancelled else { return }
            await refreshAll(for: car)
        }
    }

    /// 从后台回到前台时按需刷新（默认 90 秒节流），避免每次切前台都打满接口，
    /// 也让长时间挂后台后回来的车况不至于过旧（与哈基瑞回前台刷新车况的思路一致）。
    func refreshIfStale(minimumInterval: TimeInterval = 90) async {
        guard phase == .loggedIn, !demo, !cars.isEmpty, busyAction == nil else { return }
        if let lastAutoRefresh, Date().timeIntervalSince(lastAutoRefresh) < minimumInterval { return }
        lastAutoRefresh = Date()
        await refreshAll()
    }

    func loadState(for car: Car) async {
        guard isCurrent(car) else { return }
        if demo {
            let current = demoStates[car.vin] ?? DemoData.initialState(for: car)
            demoStates[car.vin] = current
            lastRefreshFailed[car.vin] = false
            applyState(.object(current), for: car)
            return
        }
        _ = await refreshSnapshot(for: car)
    }

    /// 手动同步只更新所选车辆，先确认该车仍在当前账号下。
    func syncWidget(for car: Car) async {
        guard !demo, isCurrent(car) else { return }
        _ = await refreshSnapshot(for: car, checkBinding: true)
    }

    private func refreshSnapshot(for car: Car, checkBinding: Bool = false) async -> Bool {
        guard !demo, isCurrent(car), !Task.isCancelled else { return false }
        let current = sessionID
        let succeeded = await perform("刷新车况") {
            if checkBinding { try await self.fetchCars() }
            try await self.requestState(for: car)
            await self.persistSessionQuietly()
        }
        guard current == sessionID, isCurrent(car), !Task.isCancelled else { return false }
        if !succeeded { lastRefreshFailed[car.vin] = true }
        return succeeded && !widgetSyncFailed
    }

    private func requestState(for car: Car) async throws {
        guard !demo, isCurrent(car), !Task.isCancelled else { throw CancellationError() }
        let request = UUID()
        stateRequests[car.vin] = request
        let value = try await client.state(vin: car.vin)
        // 退出、切账号、解绑或更新的请求都会作废这个标记。
        guard stateRequests[car.vin] == request, !demo, isCurrent(car), !Task.isCancelled
        else { throw CancellationError() }
        guard value.object?.isEmpty == false else { throw CheryError.protocolError }
        if case .string(let vin) = value["vin"], !vin.isEmpty, vin.uppercased() != car.vin.uppercased() {
            throw CheryError.protocolError
        }
        lastRefreshFailed[car.vin] = false
        applyState(value, for: car)
    }

    func displayName(for car: Car) -> String {
        if let cached = customNames[car.vin], !cached.isEmpty { return cached }
        if !demo, let saved = VehicleVisualStore.loadCustomName(for: car.vin) { return saved }
        return car.name
    }

    func widgetName(for car: Car) -> String {
        let name = displayName(for: car).trimmingCharacters(in: .whitespacesAndNewlines)
        // 云端偶尔把车架号或工厂代号当成车名，避免原样带到桌面。
        guard !name.isEmpty, !name.localizedCaseInsensitiveContains(car.vin),
              name.range(of: #"(?i)[a-z0-9]{17}|[nds]tsp|\d+\.\d{4,}|_"#, options: .regularExpression) == nil
        else { return "我的爱车" }
        return String(name.prefix(20))
    }

    func hasCustomName(for car: Car) -> Bool {
        if let cached = customNames[car.vin], !cached.isEmpty { return true }
        return !demo && VehicleVisualStore.loadCustomName(for: car.vin) != nil
    }

    func setCustomName(_ name: String, for car: Car) {
        guard isCurrent(car) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !demo { VehicleVisualStore.saveCustomName(trimmed, for: car.vin) }
        if trimmed.isEmpty {
            customNames.removeValue(forKey: car.vin)
        } else {
            customNames[car.vin] = trimmed
        }
        guard var snapshot = snapshot(for: car) else { return }
        snapshot.name = widgetName(for: car)
        snapshots[car.snapshotID] = snapshot
        if !demo { publishSnapshots() }
    }

    private func publishSnapshots() {
        guard !demo else { return }
        do {
            try SnapshotStore.save(snapshots)
            widgetSyncFailed = false
            WidgetBridge.reload()
        } catch {
            widgetSyncFailed = true
            notice = .warn("小组件同步失败，请稍后重试")
        }
    }

    private func applyState(_ value: JSON, for car: Car) {
        guard isCurrent(car) else { return }
        let now = Date()
        states[car.vin] = value
        stateTimes[car.vin] = now
        let normalizedHealth = (try? VehicleHealth.normalize(value, protocolName: car.protocolName)) ?? .null
        healths[car.vin] = normalizedHealth
        let snapshot = CarSnapshot.make(
            car: car,
            displayName: widgetName(for: car),
            state: value,
            health: normalizedHealth,
            fetchedAt: now,
            demo: demo
        )
        snapshots[car.snapshotID] = snapshot
        if !demo { publishSnapshots() }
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
            await self.persistSessionQuietly()
        }
    }

    private static func parseFeatures(for car: Car, permissions: JSON) -> JSON {
        guard car.platform == "2" else {
            return (try? VehicleCapabilities.cheryFeatures(car.raw, permissions: permissions)) ?? .null
        }
        return VehicleCapabilities.stspControls(permissions)
    }

    // MARK: - 行程记录（SDK 仅支持 DTSP / platform=1）

    /// 只读查询：记录设置 + 最近行程摘要 + 最近行程详情。失败按区块保留错误与已有数据。
    func loadTripRecord(for car: Car) async {
        guard phase == .loggedIn else { return }
        if demo {
            if car.platform == "1" {
                tripRecords[car.vin] = DemoData.tripRecord()
            } else {
                let message = "SDK 的行程记录接口仅支持 DTSP（平台 1）车辆，当前是 \(car.platformName)"
                tripRecords[car.vin] = TripRecordData(settingsError: message, summaryError: message, detailError: message)
            }
            return
        }
        guard car.platform == "1" else {
            let message = "SDK 的行程记录接口仅支持 DTSP（平台 1）车辆，当前是 \(car.platformName)"
            tripRecords[car.vin] = TripRecordData(settingsError: message, summaryError: message, detailError: message)
            return
        }
        guard busyAction == nil else { notice = .warn("上一个操作还没结束"); return }
        busyAction = "读取行程记录"
        defer { busyAction = nil }
        var data = TripRecordData()
        do { data.settings = try await client.tripRecordState(vin: car.vin) }
        catch { data.settingsError = errorText(error) }
        do { data.summary = try await client.lastTrip(vin: car.vin) }
        catch { data.summaryError = errorText(error) }
        do { data.detail = try await client.lastTripDetail(vin: car.vin) }
        catch { data.detailError = errorText(error) }
        tripRecords[car.vin] = data
    }

    private func errorText(_ error: Error) -> String {
        if let stsp = error as? STSPError {
            let detail = stsp.serverMessage.isEmpty ? stsp.extMessage : stsp.serverMessage
            return detail.isEmpty ? "服务拒绝（\(stsp.code)）" : "\(detail)（\(stsp.code)）"
        }
        if error is DTSPWakeupError {
            return "车辆未能唤醒（616），请稍后重试或确认车辆信号"
        }
        if let param = error as? DTSPParameterError {
            return param.message.isEmpty ? "参数不被车辆接受（401）" : "\(param.message)（401）"
        }
        if let chery = error as? CheryError { return message(for: chery) }
        return error.localizedDescription
    }

    // MARK: - 深链（小组件 → 车辆）

    func open(_ url: URL) {
        guard url.scheme == "cherycar", url.host == "car" else { return }
        let id = url.pathComponents.dropFirst().first ?? ""
        guard !id.isEmpty else { return }
        if phase == .starting {
            // 冷启动恢复登录态尚未结束时暂存目标车辆 ID，恢复完成后自动跳转
            pendingDeepLinkID = id
            return
        }
        guard phase == .loggedIn else {
            pendingDeepLinkID = id
            notice = .info("请先登录后再从小组件打开车辆")
            return
        }
        guard let car = cars.first(where: { $0.snapshotID == id }) else {
            notice = .warn("小组件指向的车辆不在当前账号下")
            return
        }
        deepLink = car
    }

    private func consumePendingDeepLinkIfReady() {
        guard phase == .loggedIn, let id = pendingDeepLinkID else { return }
        pendingDeepLinkID = nil
        if let car = cars.first(where: { $0.snapshotID == id }) {
            deepLink = car
        } else {
            notice = .warn("小组件指向的车辆不在当前账号下")
        }
    }

    // MARK: - 后台刷新（给小组件续命）

    func scheduleBackgroundRefresh() {
        guard !demo, phase == .loggedIn else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { /* 模拟器不支持 BGTaskScheduler，真机按系统策略调度。 */ }
    }

    /// 后台刷新专用入口：等待登录态恢复，仅刷新车况快照并准确返回结果，避免多拉权限与空跑。
    func performBackgroundRefresh() async -> Bool {
        if let task = restoreTask { await task.value }
        guard !demo, phase == .loggedIn, !cars.isEmpty else { return false }
        var anySuccess = false
        for car in cars {
            await loadState(for: car)
            if lastRefreshFailed[car.vin] == false { anySuccess = true }
        }
        scheduleBackgroundRefresh()
        return anySuccess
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

    /// STSP 开发版高级功能（26 项）。参数先经 SDK 的 `STSPFeatures.command` 离线校验，
    /// 再由 `submitSTSPFeature` 提交并等待回执；仅 STSP 车辆可用。
    @discardableResult
    func sendSTSPFeature(car: Car, feature: String, label: String, params: [String: JSON]) async -> CommandOutcome {
        await submit(label, actionKey: "stsp_feature_\(feature)", params: params, car: car) {
            try await self.client.submitSTSPFeature(vin: car.vin, feature: feature, parameters: params)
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
        transport.clear()
        var outcome = CommandOutcome(succeeded: false, message: "已提交")
        let platformInt = Int(car.platform) ?? 0
        do {
            let ticket = try await operation()
            // 同步将 DTSP/STSP 返回的真实 seq/sendId 回写磁盘并替换空 seq 占位记录，防止强杀丢失回执单号。
            try? TicketStore.shared.replacePlaceholder(with: ticket)
            pending.removeAll { $0.seq.isEmpty && $0.platform == ticket.platform && $0.vin == ticket.vin }
            upsert(ticket)
            notice = .info("\(label)已受理，正在等待回执…")
            let result = try await self.client.waitForCommand(ticket, timeout: 45, interval: 3)
            apply(result, to: ticket)
            let ok = result.status == "success"
            outcome = CommandOutcome(succeeded: ok, message: Self.describe(result))
            if ok { Haptics.success() } else { Haptics.failure() }
            await persistSessionQuietly()
        } catch let error as STSPError {
            TicketStore.shared.removePlaceholders(platform: platformInt, vin: car.vin)
            pending.removeAll { $0.seq.isEmpty && $0.platform == platformInt && $0.vin == car.vin }
            let msg = errorText(error)
            notice = .error(msg)
            outcome = CommandOutcome(succeeded: false, message: msg)
            Haptics.failure()
        } catch let error as CheryError {
            switch error {
            case .uncertain, .timeout:
                break
            default:
                TicketStore.shared.removePlaceholders(platform: platformInt, vin: car.vin)
                pending.removeAll { $0.seq.isEmpty && $0.platform == platformInt && $0.vin == car.vin }
            }
            handle(error)
            outcome = CommandOutcome(succeeded: false, message: message(for: error))
            Haptics.failure()
        } catch {
            TicketStore.shared.removePlaceholders(platform: platformInt, vin: car.vin)
            pending.removeAll { $0.seq.isEmpty && $0.platform == platformInt && $0.vin == car.vin }
            let msg = errorText(error)
            notice = .error(msg)
            outcome = CommandOutcome(succeeded: false, message: msg)
            Haptics.failure()
        }
        busyAction = nil
        if phase == .loggedIn {
            await refreshStateQuietly(car)
        }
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
        let description = Self.describe(result)
        receipts[ticket.identityKey] = description
        if result.status == "success" || result.status == "failed" {
            notice = result.status == "success"
                ? .info("\(ticket.ownerTitle)：执行成功")
                : .error("\(ticket.ownerTitle)：\(description)")
        }
    }

    static func describe(_ result: CommandResult) -> String {
        switch result.status {
        case "success": return "执行成功"
        case "failed":
            let reasonTexts = result.reasons.compactMap { item -> String? in
                let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }
            let detail = !result.message.isEmpty ? result.message : reasonTexts.joined(separator: "；")
            return detail.isEmpty
                ? "车辆返回失败（\(result.result)）"
                : "车辆返回失败：\(detail)"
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
            notice = .error(message(for: error))
        }
    }

    func message(for error: CheryError) -> String {
        switch error {
        case .business(let code):
            if let serverMsg = transport.serverMessage(for: code) {
                return "\(serverMsg)（\(code)）"
            }
            if code == "601" || code == "999" {
                return "登录凭证已失效（\(code)），请退出后重新登录"
            }
        case .http(let code):
            if let serverMsg = transport.httpMessage(for: code) {
                return "\(serverMsg)（HTTP \(code)）"
            }
        default:
            break
        }
        return Self.message(for: error)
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

    @discardableResult
    private func perform(_ label: String, _ body: @escaping () async throws -> Void) async -> Bool {
        guard busyAction == nil else { notice = .warn("上一个操作还没结束"); return false }
        busyAction = label
        transport.clear()
        defer { busyAction = nil }
        do {
            try await body()
            return true
        }
        catch let error as STSPError {
            notice = .error(errorText(error))
            return false
        }
        catch let error as CheryError {
            handle(error)
            return false
        }
        catch {
            notice = .error(errorText(error))
            return false
        }
    }
}

// MARK: - 危险动作的本机身份验证（对应哈基瑞的指纹/车控密码门）

/// 解锁、开车窗、开尾门/前备箱、开天窗、远程启动/熄火这些危险动作，
/// 在二次确认之后再用 Face ID / Touch ID / 锁屏密码验证一次机主身份。
/// 设备没有设置任何系统认证时退回普通二次确认，不阻断功能。
enum UserAuth {
    @MainActor
    static func verify(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return true
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}

/// 协议目录里的「危险动作」判定：只对真正会改变车辆物理状态/动力的指令要求身份验证。
enum ControlSafety {
    private static func value(_ key: String, in params: [String: JSON]) -> String? {
        switch params[key] {
        case .string(let text)?: return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .number(let number)?:
            return number == number.rounded() ? String(Int(number)) : String(number)
        default: return nil
        }
    }

    /// STSP 开发版功能里的危险动作：四门开启、整车/PHEV 上下电、远程启动。
    static func isDangerousSTSPFeature(_ feature: String, params: [String: JSON]) -> Bool {
        switch feature {
        case "remote_start", "vehicle_power", "phev_power":
            return true
        case "power_doors":
            return ["left_front", "right_front", "left_rear", "right_rear"].contains {
                value($0, in: params) == "1"
            }
        default:
            return false
        }
    }

    static func isDangerous(action: String, params: [String: JSON]) -> Bool {
        func value(_ key: String) -> String? {
            switch params[key] {
            case .string(let text)?: return text.trimmingCharacters(in: .whitespacesAndNewlines)
            case .number(let number)?:
                return number == number.rounded() ? String(Int(number)) : String(number)
            default: return nil
            }
        }

        switch action {
        case "lock":
            return value("lockType") == "1" // 1 = 解锁
        case "window":
            let openValues: Set<String> = ["1", "2", "3", "4"]
            if let control = value("controlType") { return openValues.contains(control) }
            return ["lfType", "rfType", "lbType", "rbType"].contains {
                openValues.contains(value($0) ?? "0")
            }
        case "sunroof":
            return (value("controlType") ?? "0") != "0" // 0 = 关闭
        case "tailgate", "front_trunk_control", "frunk_control":
            return value("controlType") == "1" // 1 = 打开
        case "engine", "vehicle_start_control", "vehicle_temp_start":
            return true
        default:
            return false
        }
    }
}

// MARK: - 快照构造（把 SDK 的 JSON 压成小组件能读的最小结构）

extension CarSnapshot {
    static func make(car: Car, displayName: String? = nil, state: JSON, health: JSON, fetchedAt: Date, demo: Bool) -> CarSnapshot {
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
            name: displayName ?? car.name,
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
