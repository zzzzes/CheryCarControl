import SwiftUI
import CheryVehicleSDK

// MARK: - 车库卡片

struct GarageCarCard: View {
    let car: Car
    let snapshot: CarSnapshot?
    let pendingCount: Int

    private var lockTone: Theme.Tone {
        switch snapshot?.locked {
        case .some(true): return .ok
        case .some(false): return .warn
        case .none: return .neutral
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.heroGradient)
                    Image(systemName: "car.side.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(car.name)
                            .font(.system(size: 17, weight: .bold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    Text("\(car.maskedPlate) · \(car.maskedVIN)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        StatusChip(
                            text: snapshot?.lockText ?? "门锁未知",
                            tone: lockTone,
                            icon: snapshot?.locked == false ? "lock.open.fill" : "lock.fill"
                        )
                        if snapshot?.tyreWarning == true {
                            StatusChip(text: "胎压告警", tone: .bad, icon: "exclamationmark.triangle.fill")
                        }
                        if pendingCount > 0 {
                            StatusChip(text: "\(pendingCount) 条指令", tone: .warn)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                metricPill(title: "综合续航", value: "\(snapshot?.rangeText ?? "—") km", accent: true)
                metricPill(title: "电量", value: snapshot?.batteryText ?? "—")
                metricPill(title: "燃油", value: snapshot?.fuelText ?? "—")
            }

            HStack {
                Text(snapshot.map { "最近同步：\($0.fetchedAgo)" } ?? "尚未同步车况")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("切换此车")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
        .card(padding: 16)
    }

    private func metricPill(title: String, value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.numeric(14, .bold))
                .foregroundStyle(accent ? Theme.accent : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// 记录使用车主能读懂的名称，保留原始动作标识给回执查询。
extension CommandTicket {
    var ownerTitle: String {
        switch action {
        case "lock": return "锁车"
        case "unlock": return "解锁"
        case "engine_start", "start_engine": return "远程启动"
        case "engine_stop", "stop_engine": return "远程熄火"
        case "engine": return "发动机"
        case "air": return "空调与除霜"
        case "find_car": return "寻车"
        case "window", "window_open", "window_close", "window_vent": return "车窗"
        case "sunroof": return "天窗"
        case "tailgate", "tailgate_open", "tailgate_close": return "尾门"
        case "frunk_control": return "前备箱"
        case "seat": return "座椅"
        case "steering_wheel_control": return "方向盘加热"
        case "charge_start_stop_control": return "充电"
        default: return seq.hasPrefix("DEMO-") ? action : "车辆控制"
        }
    }
}

// MARK: - 指令票据行

struct PendingTicketRow: View {
    @EnvironmentObject private var service: CarService
    let ticket: CommandTicket
    let receipt: String?

    @State private var querying = false
    @State private var confirmingDelete = false

    private var isSuccess: Bool { receipt == "执行成功" }
    private var isFailed: Bool { receipt?.hasPrefix("车辆返回失败") == true }
    private var isFinal: Bool { isSuccess || isFailed }

    private var tone: Theme.Tone {
        if isSuccess { return .ok }
        if isFailed { return .bad }
        return .warn
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Theme.tint(tone).opacity(0.14))
                Image(systemName: isSuccess ? "checkmark" : isFailed ? "xmark" : "clock")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.tint(tone))
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(ticket.ownerTitle).font(.system(size: 14, weight: .semibold))
                if service.cars.count > 1, let car = service.cars.first(where: { $0.vin == ticket.vin }) {
                    Text(service.displayName(for: car)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(receipt ?? (ticket.seq.isEmpty ? "结果未知，请核对车况" : "等待车辆回复"))
                    .font(.caption2)
                    .foregroundStyle(isFinal ? Theme.tint(tone) : .secondary)
            }
            Spacer(minLength: 8)

            if !isFinal && !ticket.seq.isEmpty {
                Button {
                    Task {
                        querying = true
                        await service.query(ticket)
                        querying = false
                    }
                } label: {
                    if querying {
                        ProgressView().scaleEffect(0.75)
                    } else {
                        Text("查询")
                    }
                }
                .buttonStyle(GhostButtonStyle())
                .frame(width: 64)
                .controlSize(.small)
                .disabled(querying || service.busyAction != nil)
            }
            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .confirmationDialog(
                isFinal ? "移除这条指令记录？" : "该指令尚未确认终态，移除后将无法再查回执，确认移除？",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("确认移除", role: .destructive) {
                    service.forget(ticket)
                }
                Button("取消", role: .cancel) {}
            }
        }
        .padding(.vertical, 2)
    }
}
