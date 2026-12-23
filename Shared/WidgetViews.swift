import SwiftUI

/// 小组件内容视图（App 内预览页与 WidgetKit 扩展共用）。
struct WidgetSmallView: View {
    let snapshot: CarSnapshot

    private var lockTone: Theme.Tone {
        switch snapshot.locked {
        case .some(true): return .ok
        case .some(false): return .warn
        case .none: return .neutral
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(snapshot.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: snapshot.locked == nil ? "lock.slash" : (snapshot.locked == false ? "lock.open.fill" : "lock.fill"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.tint(lockTone))
            }

            Spacer(minLength: 2)

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(snapshot.rangeText)
                        .font(Theme.numeric(30, .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text("km")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Text(snapshot.lockText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tint(lockTone))
            }

            Spacer(minLength: 2)

            HStack(spacing: 8) {
                if let battery = snapshot.batteryPercent {
                    miniEnergy(icon: "bolt.fill", text: "\(CarSnapshot.trim(battery))%", color: Theme.tint(.ok))
                }
                if let fuel = snapshot.fuelPercent {
                    miniEnergy(icon: "fuelpump.fill", text: "\(CarSnapshot.trim(fuel))%", color: Theme.tint(.warn))
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 4) {
                if snapshot.demo {
                    Text("演示")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.tint(.warn))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Theme.tint(.warn).opacity(0.14), in: Capsule())
                }
                Text(snapshot.fetchedAt, style: .relative)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func miniEnergy(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(color)
            Text(text)
                .font(Theme.numeric(11, .semibold))
                .foregroundStyle(.secondary)
        }
    }
}

struct WidgetMediumView: View {
    let snapshot: CarSnapshot

    private var lockTone: Theme.Tone {
        switch snapshot.locked {
        case .some(true): return .ok
        case .some(false): return .warn
        case .none: return .neutral
        }
    }

    private var columns: [GridItem] {
        [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Theme.tint(lockTone))
                        .frame(width: 7, height: 7)
                    Text(snapshot.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }

                StatusChip(
                    text: snapshot.lockText,
                    tone: lockTone,
                    icon: snapshot.locked == nil ? "lock.slash" : (snapshot.locked == false ? "lock.open.fill" : "lock.fill")
                )

                Spacer(minLength: 2)

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(snapshot.rangeText)
                        .font(Theme.numeric(32, .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("km")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 4) {
                    if snapshot.demo {
                        Text("演示")
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.tint(.warn))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Theme.tint(.warn).opacity(0.14), in: Capsule())
                    }
                    Text(snapshot.fetchedAt, style: .relative)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 126, maxHeight: .infinity, alignment: .leading)

            Divider().padding(.vertical, 4)

            LazyVGrid(columns: columns, spacing: 10) {
                cell("动力", snapshot.engineText, snapshot.engineOn == true ? .warn : .neutral)
                cell("空调", snapshot.acText, snapshot.acOn == true ? .accent : .neutral)
                cell("电量", snapshot.batteryText, snapshot.batteryPercent != nil ? .ok : .neutral)
                cell("燃油", snapshot.fuelText, snapshot.fuelPercent != nil ? .warn : .neutral)
                cell("里程", shortOdometerText, .neutral)
                cell("胎压", tyreText, tyreTone)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var shortOdometerText: String {
        guard let km = snapshot.odometerKm else { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: km)) ?? CarSnapshot.trim(km)
    }

    /// 三态：true 告警 / false 四轮明确正常 / nil 未知。nil 绝不显示为正常。
    private var tyreText: String {
        switch snapshot.tyreWarning {
        case .some(true): return "告警"
        case .some(false): return "正常"
        case .none: return "未知"
        }
    }

    private var tyreTone: Theme.Tone {
        switch snapshot.tyreWarning {
        case .some(true): return .bad
        case .some(false): return .ok
        case .none: return .neutral
        }
    }

    private func cell(_ title: String, _ value: String, _ tone: Theme.Tone) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(Theme.numeric(13, .bold))
                .foregroundStyle(tone == .neutral ? .primary : Theme.tint(tone))
                .lineLimit(1)
                .minimumScaleFactor(0.62)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct WidgetEmptyView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "car.side")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text("暂无车况")
                .font(.system(size: 12, weight: .semibold))
            Text("打开应用同步或重新选车")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// iOS 17+ 必须用 containerBackground；iOS 16 直接铺底色。
    @ViewBuilder
    func widgetBackground(_ color: Color) -> some View {
        if #available(iOSApplicationExtension 17.0, iOS 17.0, *) {
            containerBackground(for: .widget) { color }
        } else {
            padding(12).background(color)
        }
    }
}
