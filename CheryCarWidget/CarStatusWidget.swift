import WidgetKit
import SwiftUI
#if canImport(AppIntents)
import AppIntents
#endif

@main
struct CheryCarWidgetBundle: WidgetBundle {
    var body: some Widget {
        CarStatusWidget()
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: CarSnapshot?
}

// MARK: - iOS 17+ 多车选择 Intent

#if canImport(AppIntents)
@available(iOS 17.0, *)
struct CarSnapshotEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "车辆"
    static var defaultQuery = CarSnapshotQuery()

    let id: String
    let displayName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)")
    }
}

@available(iOS 17.0, *)
struct CarSnapshotQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [CarSnapshotEntity] {
        let all = SnapshotStore.allSnapshots()
        return identifiers.compactMap { id in
            if id == "latest" {
                return CarSnapshotEntity(id: "latest", displayName: "最近刷新的车辆")
            }
            guard let item = all.first(where: { $0.id == id }) else { return nil }
            return CarSnapshotEntity(id: item.id, displayName: "\(item.name) (\(item.id))")
        }
    }

    func suggestedEntities() async throws -> [CarSnapshotEntity] {
        var result = [CarSnapshotEntity(id: "latest", displayName: "最近刷新的车辆")]
        result += SnapshotStore.allSnapshots().map {
            CarSnapshotEntity(id: $0.id, displayName: "\($0.name) (\($0.id))")
        }
        return result
    }

    func defaultResult() async -> CarSnapshotEntity? {
        CarSnapshotEntity(id: "latest", displayName: "最近刷新的车辆")
    }
}

@available(iOS 17.0, *)
struct SelectCarIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "选择车辆"
    static var description = IntentDescription("选择桌面小组件展示的车辆；默认显示最近刷新的车辆。")

    @Parameter(title: "车辆")
    var vehicle: CarSnapshotEntity?
}

@available(iOS 17.0, *)
struct ConfigurableSnapshotProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: .placeholder)
    }

    func snapshot(for configuration: SelectCarIntent, in context: Context) async -> SnapshotEntry {
        if context.isPreview {
            return SnapshotEntry(date: Date(), snapshot: .placeholder)
        }
        return SnapshotEntry(date: Date(), snapshot: resolvedSnapshot(for: configuration))
    }

    func timeline(for configuration: SelectCarIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        let entry = SnapshotEntry(date: Date(), snapshot: resolvedSnapshot(for: configuration))
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        return Timeline(entries: [entry], policy: .after(next))
    }

    private func resolvedSnapshot(for configuration: SelectCarIntent) -> CarSnapshot? {
        let selected = configuration.vehicle?.id
        let targetID = (selected == nil || selected == "latest") ? nil : selected
        return SnapshotStore.snapshot(for: targetID)
    }
}
#endif

// MARK: - iOS 16 兼容静态 Provider

struct LegacySnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: context.isPreview ? .placeholder : SnapshotStore.defaultSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let entry = SnapshotEntry(date: Date(), snapshot: SnapshotStore.defaultSnapshot())
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

// MARK: - Widget 入口

struct CarStatusWidget: Widget {
    var body: some WidgetConfiguration {
        makeConfiguration()
            .configurationDisplayName("车辆状态")
            .description("门锁、续航、电量与胎压。长按可切换车辆，小组件不单独联网。")
            .supportedFamilies([.systemSmall, .systemMedium])
    }

    private func makeConfiguration() -> some WidgetConfiguration {
        #if canImport(AppIntents)
        if #available(iOS 17.0, *) {
            return AppIntentConfiguration(
                kind: "CarStatus",
                intent: SelectCarIntent.self,
                provider: ConfigurableSnapshotProvider()
            ) { entry in
                CarStatusWidgetView(entry: entry)
            }
        }
        #endif
        return StaticConfiguration(kind: "CarStatus", provider: LegacySnapshotProvider()) { entry in
            CarStatusWidgetView(entry: entry)
        }
    }
}

struct CarStatusWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                switch family {
                case .systemMedium: WidgetMediumView(snapshot: snapshot)
                default: WidgetSmallView(snapshot: snapshot)
                }
            } else {
                WidgetEmptyView()
            }
        }
        .widgetURL(entry.snapshot.flatMap { URL(string: "cherycar://car/\($0.id)") })
        .widgetBackground(Theme.card)
    }
}
