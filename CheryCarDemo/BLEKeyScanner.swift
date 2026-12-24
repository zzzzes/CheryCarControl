#if INTERNAL_TOOLS
import CoreBluetooth
import CheryVehicleSDK
import SwiftUI
import UIKit

// MARK: - 阶段 1：纯只读蓝牙钥匙探测模型（绝不连接、不配对、不写 GATT）

/// 车机 BLE 候选广播记录。只从系统广播包与已连接外设读取，不建立连接。
struct BLEKeyCandidate: Identifiable, Equatable {
    enum ProtocolHint: String, Equatable {
        case ingeek = "INGEEK (艾瑞泽 8 目标)"
        case snb = "SNB (新通道)"
        case cheryName = "奇瑞车机名称匹配"
        case other = "其他 BLE 设备"

        var isCheryCandidate: Bool { self != .other }

        var tone: Theme.Tone {
            switch self {
            case .ingeek: return .ok
            case .snb: return .accent
            case .cheryName: return .warn
            case .other: return .neutral
            }
        }
    }

    let id: UUID
    var name: String
    var rssi: Int?
    var serviceUUIDs: [String]
    var manufacturerCompanyID: String?
    var manufacturerHex: String?
    var isConnectable: Bool?
    var isSystemConnected: Bool
    var protocolHint: ProtocolHint
    var lastSeen: Date

    var shortID: String { String(id.uuidString.prefix(8)) }

    var rssiText: String {
        guard let rssi else { return isSystemConnected ? "系统已连" : "—" }
        return "\(rssi) dBm"
    }

    var signalBars: Int {
        guard let rssi else { return isSystemConnected ? 4 : 0 }
        if rssi >= -60 { return 4 }
        if rssi >= -72 { return 3 }
        if rssi >= -84 { return 2 }
        return 1
    }
}

/// 从 `vehicles()` 与 `VehicleFeatures` 提取的云端蓝牙钥匙静态字段（只读诊断，不发起额外请求）。
struct VehicleBLEMetadata {
    let dkType: String?
    let dkVersion: String?
    let bleMacMasked: String?
    let bleMacPresent: Bool
    let hostName: String?
    let extraBleFields: [(key: String, value: String)]

    init(car: Car, features: JSON) {
        let raw = car.raw
        let bleNode = features["vehicle_configuration"]["bluetooth_key"]

        func nonEmpty(_ candidates: [JSON]) -> String? {
            for item in candidates {
                let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            }
            return nil
        }

        let dk = nonEmpty([raw["dkType"], bleNode["dk_type"]])
        let ver = nonEmpty([raw["dkVersion"], raw["dk_version"], bleNode["dk_version"]])
        let macRaw = nonEmpty([raw["bleMac"], raw["bluetoothMac"], raw["mac"]])
        let host = nonEmpty([raw["hostName"], raw["bleName"], raw["bluetoothName"]])

        self.dkType = dk
        self.dkVersion = ver
        self.hostName = host

        if let mac = macRaw {
            self.bleMacPresent = true
            self.bleMacMasked = Self.maskMAC(mac)
        } else if case .bool(let flag) = bleNode["address_present"] {
            self.bleMacPresent = flag
            self.bleMacMasked = flag ? "已配置（脱敏）" : nil
        } else {
            self.bleMacPresent = false
            self.bleMacMasked = nil
        }

        var extras: [(String, String)] = []
        if let obj = raw.object {
            let ignored: Set<String> = ["dkType", "dkVersion", "bleMac", "hostName"]
            for (k, v) in obj.sorted(by: { $0.key < $1.key }) where !ignored.contains(k) {
                let lower = k.lowercased()
                if lower.contains("ble") || lower.contains("blue") || lower.contains("dk") || lower.contains("key") {
                    let val = v.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty {
                        let safeVal = lower.contains("mac") ? Self.maskMAC(val) : val
                        extras.append((k, safeVal))
                    }
                }
            }
        }
        self.extraBleFields = extras
    }

    var dkTypeSummary: String {
        guard let dkType else { return "未返回" }
        if dkType == "0" { return "0（未配置/无蓝牙钥匙）" }
        return "\(dkType)（已配置）"
    }

    private static func maskMAC(_ raw: String) -> String {
        let cleaned = raw.uppercased().replacingOccurrences(of: "-", with: ":")
        let parts = cleaned.split(separator: ":")
        if parts.count == 6 {
            return "\(parts[0]):\(parts[1]):**:**:\(parts[4]):\(parts[5])"
        }
        if cleaned.count >= 6 {
            return "\(cleaned.prefix(4))••••\(cleaned.suffix(2))"
        }
        return "已配置"
    }
}

// MARK: - 只读 CoreBluetooth 扫描器

@MainActor
final class BLEKeyScanner: NSObject, ObservableObject {
    static let ingeekPrimaryUUID = CBUUID(string: "FFF0")
    static let ingeekCompatUUID = CBUUID(string: "FFE0")
    static let snbPrimaryUUID = CBUUID(string: "FFEF")
    static let knownServiceUUIDs: [CBUUID] = [ingeekPrimaryUUID, ingeekCompatUUID, snbPrimaryUUID]

    @Published private(set) var managerState: CBManagerState = .unknown
    @Published private(set) var isScanning = false
    @Published private(set) var remainingSeconds = 0
    @Published private(set) var candidates: [BLEKeyCandidate] = []
    @Published private(set) var totalDiscoveredCount = 0
    @Published private(set) var statusMessage = "点击下方按钮开始只读蓝牙扫描（15 秒自动结束）"

    private var central: CBCentralManager?
    private var byID: [UUID: BLEKeyCandidate] = [:]
    private var countdownTask: Task<Void, Never>?
    private var startRequestedWhenReady = false

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    var stateLabel: String {
        if Self.isSimulator && managerState != .poweredOn {
            return "模拟器无蓝牙硬件"
        }
        switch managerState {
        case .poweredOn: return "蓝牙已开启"
        case .poweredOff: return "系统蓝牙未开启"
        case .unauthorized: return "未授予蓝牙权限"
        case .unsupported: return "设备不支持低功耗蓝牙"
        case .resetting: return "蓝牙模块重置中"
        case .unknown: return "等待初始化"
        @unknown default: return "未知状态"
        }
    }

    var stateTone: Theme.Tone {
        switch managerState {
        case .poweredOn: return .ok
        case .poweredOff, .unauthorized, .unsupported: return .bad
        case .resetting, .unknown: return .warn
        @unknown default: return .neutral
        }
    }

    var authorizationHint: String? {
        if Self.isSimulator {
            return "iOS 模拟器不包含真实 BLE 射频模块。请用 Xcode 签名安装到你的真机 iPhone，走到艾瑞泽 8 旁边再点击扫描。"
        }
        switch managerState {
        case .poweredOff:
            return "请在系统「设置 → 蓝牙」或控制中心打开蓝牙后再扫描。"
        case .unauthorized:
            return "请在系统「设置 → 隐私与安全性 → 蓝牙」中允许本 App 访问蓝牙。"
        case .unsupported:
            return "当前设备不支持 CoreBluetooth BLE 扫描。"
        default:
            return nil
        }
    }

    func prepare() {
        guard central == nil else {
            if managerState == .poweredOn { refreshSystemConnected() }
            return
        }
        // showPowerAlert = false 避免刚打开页面就强弹系统警告，用户点扫描时自然提示
        central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func startScan(duration: Int = 15) {
        prepare()
        guard let central else { return }

        if Self.isSimulator && central.state != .poweredOn {
            statusMessage = "当前运行在模拟器，无法扫描真实车辆蓝牙；请在真机 iPhone 上靠近车辆测试。"
            return
        }

        if central.state != .poweredOn {
            startRequestedWhenReady = true
            statusMessage = "等待系统蓝牙就绪（当前：\(stateLabel)）…"
            return
        }

        beginScanNow(central: central, duration: duration)
    }

    func stopScan(reason: String? = nil) {
        startRequestedWhenReady = false
        countdownTask?.cancel()
        countdownTask = nil
        if let central, central.isScanning {
            central.stopScan()
        }
        isScanning = false
        remainingSeconds = 0
        if let reason {
            statusMessage = reason
        }
    }

    func clearResults() {
        byID.removeAll()
        publishSorted()
        refreshSystemConnected()
    }

    func refreshSystemConnected() {
        guard let central, central.state == .poweredOn else { return }
        let connected = central.retrieveConnectedPeripherals(withServices: Self.knownServiceUUIDs)
        let now = Date()
        for peripheral in connected {
            let name = (peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "已连接数字钥匙"
            var entry = byID[peripheral.identifier] ?? BLEKeyCandidate(
                id: peripheral.identifier,
                name: name,
                rssi: nil,
                serviceUUIDs: [],
                manufacturerCompanyID: nil,
                manufacturerHex: nil,
                isConnectable: true,
                isSystemConnected: true,
                protocolHint: Self.classify(name: name, serviceUUIDs: []),
                lastSeen: now
            )
            entry.isSystemConnected = true
            if entry.name == "未命名设备" { entry.name = name }
            if entry.protocolHint == .other {
                entry.protocolHint = Self.classify(name: entry.name, serviceUUIDs: entry.serviceUUIDs)
                if entry.protocolHint == .other { entry.protocolHint = .ingeek }
            }
            entry.lastSeen = now
            byID[peripheral.identifier] = entry
        }
        publishSorted()
    }

    private func beginScanNow(central: CBCentralManager, duration: Int) {
        stopScan()
        byID.removeAll()
        refreshSystemConnected()

        // 不按 Service UUID 过滤：部分车型仅把 CHR/CHERY_DK 放在本地名而不在主广播包放 FFF0，
        // 宽扫 + 客户端分类才能避免漏扫。全程只读不连接。
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        isScanning = true
        remainingSeconds = duration
        statusMessage = "正在监听周边 BLE 广播（仅只读扫描，不连接车机）…"

        countdownTask = Task { [weak self] in
            guard let self else { return }
            var left = duration
            while left > 0, !Task.isCancelled {
                self.remainingSeconds = left
                try? await Task.sleep(for: .seconds(1))
                left -= 1
            }
            guard !Task.isCancelled else { return }
            let matched = self.candidates.filter { $0.protocolHint.isCheryCandidate || $0.isSystemConnected }.count
            self.stopScan(reason: matched > 0
                ? "扫描完成：发现 \(matched) 个疑似奇瑞/INGEEK 车机候选（共监听 \(self.totalDiscoveredCount) 台周边设备）"
                : "扫描完成：未发现 FFF0 / CHR* 车机广播（共监听 \(self.totalDiscoveredCount) 台设备，可勾选下方开关查看全部）")
        }
    }

    private func publishSorted() {
        totalDiscoveredCount = byID.count
        candidates = byID.values.sorted { lhs, rhs in
            if lhs.isSystemConnected != rhs.isSystemConnected { return lhs.isSystemConnected }
            let lp = Self.priority(lhs.protocolHint)
            let rp = Self.priority(rhs.protocolHint)
            if lp != rp { return lp < rp }
            let lr = lhs.rssi ?? -120
            let rr = rhs.rssi ?? -120
            if lr != rr { return lr > rr }
            return lhs.name < rhs.name
        }
    }

    private static func priority(_ hint: BLEKeyCandidate.ProtocolHint) -> Int {
        switch hint {
        case .ingeek: return 0
        case .cheryName: return 1
        case .snb: return 2
        case .other: return 3
        }
    }

    private static func classify(name: String, serviceUUIDs: [String]) -> BLEKeyCandidate.ProtocolHint {
        let upperUUIDs = Set(serviceUUIDs.map { $0.uppercased() })
        if upperUUIDs.contains("FFF0") || upperUUIDs.contains("FFE0")
            || upperUUIDs.contains("0000FFF0-0000-1000-8000-00805F9B34FB")
            || upperUUIDs.contains("0000FFE0-0000-1000-8000-00805F9B34FB") {
            return .ingeek
        }
        if upperUUIDs.contains("FFEF")
            || upperUUIDs.contains("0000FFEF-0000-1000-8000-00805F9B34FB") {
            return .snb
        }
        let upperName = name.uppercased()
        if upperName.hasPrefix("CHR") || upperName.hasPrefix("CHERY") || upperName.contains("CHERY_DK") || upperName.contains("INGEEK") {
            return .cheryName
        }
        return .other
    }

    /// 生成脱敏诊断文本，便于真机靠近实车扫描后核对协议通道。
    func diagnosticReport(car: Car, demo: Bool, metadata: VehicleBLEMetadata, includeAll: Bool) -> String {
        var lines: [String] = []
        lines.append("=== 奇瑞蓝牙钥匙阶段 1 探测报告（只读）===")
        lines.append("车型：\(car.name) | 平台：\(car.platformName) (\(car.platform)) | 数据源：\(demo ? "离线演示" : "实时账号")")
        lines.append("云端字段：dkType=\(metadata.dkType ?? "nil"), dkVersion=\(metadata.dkVersion ?? "nil"), bleMac=\(metadata.bleMacMasked ?? "nil"), hostName=\(metadata.hostName ?? "nil")")
        if !metadata.extraBleFields.isEmpty {
            let extra = metadata.extraBleFields.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            lines.append("其他蓝牙字段：\(extra)")
        }
        lines.append("本机状态：\(stateLabel) | 总监听设备：\(totalDiscoveredCount)")
        let list = includeAll
            ? candidates
            : candidates.filter { $0.protocolHint.isCheryCandidate || $0.isSystemConnected }
        if list.isEmpty {
            lines.append("匹配候选：无")
        } else {
            lines.append("候选列表（\(list.count) 项）：")
            for item in list.prefix(20) {
                let uuids = item.serviceUUIDs.isEmpty ? "无" : item.serviceUUIDs.joined(separator: ",")
                let mfg = item.manufacturerHex.map { "mfg(\(item.manufacturerCompanyID ?? "?")):\($0)" } ?? "无"
                let conn = item.isSystemConnected ? " [系统已连]" : ""
                lines.append("- \(item.name)\(conn) | \(item.protocolHint.rawValue) | RSSI=\(item.rssiText) | UUIDs=[\(uuids)] | \(mfg) | id=\(item.shortID)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

extension BLEKeyScanner: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            self.managerState = state
            if state == .poweredOn {
                self.refreshSystemConnected()
                if self.startRequestedWhenReady {
                    self.startRequestedWhenReady = false
                    self.beginScanNow(central: central, duration: 15)
                }
            } else if self.isScanning {
                self.stopScan(reason: "蓝牙状态变更（\(self.stateLabel)），扫描已停止")
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let periphName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (localName?.isEmpty == false ? localName : nil)
            ?? (periphName?.isEmpty == false ? periphName : nil)
            ?? "未命名设备"

        var uuidSet: [String] = []
        for key in [
            CBAdvertisementDataServiceUUIDsKey,
            CBAdvertisementDataOverflowServiceUUIDsKey,
            CBAdvertisementDataSolicitedServiceUUIDsKey,
        ] {
            if let uuids = advertisementData[key] as? [CBUUID] {
                for u in uuids where !uuidSet.contains(u.uuidString) {
                    uuidSet.append(u.uuidString)
                }
            }
        }

        var companyID: String?
        var mfgHex: String?
        if let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, !mfg.isEmpty {
            if mfg.count >= 2 {
                let code = UInt16(mfg[0]) | (UInt16(mfg[1]) << 8)
                companyID = String(format: "0x%04X", code)
            }
            mfgHex = mfg.prefix(24).map { String(format: "%02X", $0) }.joined()
        }

        let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue
        let rssiInt = RSSI.intValue == 127 ? nil : RSSI.intValue
        let id = peripheral.identifier
        let now = Date()

        Task { @MainActor in
            var entry = self.byID[id] ?? BLEKeyCandidate(
                id: id,
                name: resolvedName,
                rssi: rssiInt,
                serviceUUIDs: uuidSet,
                manufacturerCompanyID: companyID,
                manufacturerHex: mfgHex,
                isConnectable: connectable,
                isSystemConnected: false,
                protocolHint: Self.classify(name: resolvedName, serviceUUIDs: uuidSet),
                lastSeen: now
            )

            if resolvedName != "未命名设备" { entry.name = resolvedName }
            if let rssiInt { entry.rssi = rssiInt }
            for u in uuidSet where !entry.serviceUUIDs.contains(u) {
                entry.serviceUUIDs.append(u)
            }
            if let companyID { entry.manufacturerCompanyID = companyID }
            if let mfgHex { entry.manufacturerHex = mfgHex }
            if let connectable { entry.isConnectable = connectable }
            entry.protocolHint = Self.classify(name: entry.name, serviceUUIDs: entry.serviceUUIDs)
            entry.lastSeen = now

            self.byID[id] = entry
            self.publishSorted()
        }
    }
}

// MARK: - 阶段 1 UI：蓝牙钥匙探测与诊断页

struct BLEKeyDiagnosticView: View {
    let car: Car
    @EnvironmentObject private var service: CarService
    @Environment(\.dismiss) private var dismiss

    @StateObject private var scanner = BLEKeyScanner()
    @State private var showAllDevices = false
    @State private var copiedFeedback = false

    private var metadata: VehicleBLEMetadata {
        VehicleBLEMetadata(car: car, features: service.features(for: car))
    }

    private var displayedCandidates: [BLEKeyCandidate] {
        if showAllDevices { return scanner.candidates }
        return scanner.candidates.filter { $0.protocolHint.isCheryCandidate || $0.isSystemConnected }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                safetyBanner
                cloudMetadataCard
                scannerControlCard
                candidatesCard
                fieldGuideCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("蓝牙钥匙探测")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") {
                    scanner.stopScan()
                    dismiss()
                }
            }
        }
        .onAppear {
            scanner.prepare()
            if service.features(for: car) == .null {
                Task { await service.loadCapabilities(for: car) }
            }
        }
        .onDisappear { scanner.stopScan() }
    }

    private var safetyBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.tint(.ok))
            VStack(alignment: .leading, spacing: 3) {
                Text("阶段 1 · 纯只读蓝牙扫描（零风险）")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("本页只监听周边 BLE 广播与系统已连接外设，不发起配对、不写入钥匙槽，不会影响实体钥匙或官方 App 蓝牙钥匙。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 13, radius: 16)
    }

    private var cloudMetadataCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: "车辆云端数字钥匙信息", icon: "key.radiowaves.forward.fill")
                if service.demo {
                    StatusChip(text: "演示数据", tone: .warn)
                }
            }

            metaRow("当前车辆", value: "\(service.displayName(for: car))（\(car.platformName)）")
            Divider()
            metaRow("平台原始值 (platform)", value: car.platform.isEmpty ? "空（未分配）" : car.platform)
            Divider()
            let supportControlText = car.raw["supportControl"].text.trimmingCharacters(in: .whitespacesAndNewlines)
            metaRow("云端远控标记 (supportControl)", value: supportControlText.isEmpty ? "未返回" : supportControlText)
            let rawModel = car.raw["vehicleName"].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawModel.isEmpty, rawModel != service.displayName(for: car) {
                Divider()
                metaRow("云端原始车型码", value: rawModel)
            }
            Divider()
            metaRow("数字钥匙类型 (dkType)", value: metadata.dkTypeSummary)
            Divider()
            metaRow("协议版本 (dkVersion)", value: metadata.dkVersion ?? "未返回")
            Divider()
            metaRow("车机蓝牙 MAC (bleMac)", value: metadata.bleMacMasked ?? "未返回")
            Divider()
            metaRow("蓝牙广播名 (hostName)", value: metadata.hostName ?? "未返回")

            ForEach(metadata.extraBleFields, id: \.key) { item in
                Divider()
                metaRow(item.key, value: item.value)
            }

            if service.demo {
                Text("提示：当前处于离线演示模式，演示数据默认 dkType=0；登录你的真实奇瑞账号后，这里会显示你那台艾瑞泽 8 的实车配置。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
        .card(padding: 14, radius: 18)
    }

    private var scannerControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "近场 BLE 广播监听", icon: "dot.radiowaves.left.and.right")
                StatusChip(text: scanner.stateLabel, tone: scanner.stateTone)
            }

            if let hint = scanner.authorizationHint {
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tint(.warn))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.tint(.warn).opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    if scanner.isScanning {
                        scanner.stopScan(reason: "已手动停止扫描（共监听 \(scanner.totalDiscoveredCount) 台设备）")
                    } else {
                        scanner.startScan(duration: 15)
                    }
                } label: {
                    HStack(spacing: 7) {
                        if scanner.isScanning {
                            ProgressView()
                                .scaleEffect(0.8)
                                .tint(.white)
                            Text("停止扫描（\(scanner.remainingSeconds)s）")
                        } else {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                            Text("开始 15 秒扫描")
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        scanner.isScanning ? Theme.tint(.warn) : Theme.accent,
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    let report = scanner.diagnosticReport(
                        car: car,
                        demo: service.demo,
                        metadata: metadata,
                        includeAll: showAllDevices
                    )
                    UIPasteboard.general.string = report
                    copiedFeedback = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.8))
                        copiedFeedback = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                        Text(copiedFeedback ? "已复制" : "复制报告")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(copiedFeedback ? Theme.tint(.ok) : Theme.accent)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 12)
                    .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.cardStroke))
                }
                .buttonStyle(.plain)
            }

            Toggle("显示周边全部 BLE 设备（默认仅显示 FFF0 / CHR* 等奇瑞候选）", isOn: $showAllDevices)
                .font(.system(size: 12.5))
                .tint(Theme.accent)

            Text(scanner.statusMessage)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .card(padding: 14, radius: 18)
    }

    private var candidatesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: showAllDevices ? "周边全部 BLE 设备" : "疑似奇瑞 / INGEEK 车机候选",
                icon: "car.badge.gearshape",
                trailing: "\(displayedCandidates.count) 台"
            )

            if displayedCandidates.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "wave.3.right")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(scanner.isScanning ? "正在靠近车机监听 FFF0 / CHR* 广播…" : "暂无匹配到的车辆蓝牙设备")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    if !showAllDevices, scanner.totalDiscoveredCount > 0 {
                        Text("已监听到 \(scanner.totalDiscoveredCount) 台其他 BLE 设备，打开上方开关可查看原始广播名。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 9) {
                    ForEach(displayedCandidates) { item in
                        candidateRow(item)
                    }
                }
            }
        }
        .card(padding: 14, radius: 18)
    }

    private func candidateRow(_ item: BLEKeyCandidate) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(item.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                StatusChip(text: item.protocolHint.rawValue, tone: item.protocolHint.tone)
                Spacer(minLength: 4)
                Text(item.rssiText)
                    .font(Theme.numeric(11.5, .semibold))
                    .foregroundStyle(item.signalBars >= 3 ? Theme.tint(.ok) : .secondary)
            }

            HStack(spacing: 8) {
                Text("ID \(item.shortID)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                if item.isSystemConnected {
                    Text("· 系统已连接")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.tint(.ok))
                }
                if !item.serviceUUIDs.isEmpty {
                    Text("· UUID: \(item.serviceUUIDs.joined(separator: ", "))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if let hex = item.manufacturerHex {
                Text("厂商数据 (\(item.manufacturerCompanyID ?? "—")): \(hex)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    item.protocolHint == .ingeek ? Theme.tint(.ok).opacity(0.42) : Theme.cardStroke,
                    lineWidth: 0.9
                )
        )
    }

    private var fieldGuideCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("真机实测步骤（走近车旁 1–3 米即可）", systemImage: "info.circle")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("1. 将本 App 安装到真机 iPhone，登录账号查看上方 dkType 与 bleMac；\n2. 走到艾瑞泽 8 车门旁点「开始 15 秒扫描」，确认能否扫到 FFF0 或 CHR* 广播；\n3. 点「复制报告」即可核验你这台车的实际蓝牙通道，再决定下一步 INGEEK 解锁接入。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 13, radius: 16)
    }

    private func metaRow(_ title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
        }
    }
}
#endif
