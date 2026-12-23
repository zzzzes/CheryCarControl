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
        return identifiers.map { id in
            if id == "latest" {
                return CarSnapshotEntity(id: id, displayName: "最近刷新的车辆")
            }
            // 保留失效的选择，否则系统可能把它重置为默认车辆。
            let name = all.first(where: { $0.id == id })?.name ?? "车辆暂不可用"
            return CarSnapshotEntity(id: id, displayName: name)
        }
    }

    func suggestedEntities() async throws -> [CarSnapshotEntity] {
        var result = [CarSnapshotEntity(id: "latest", displayName: "最近刷新的车辆")]
        result += SnapshotStore.allSnapshots().map {
            CarSnapshotEntity(id: $0.id, displayName: $0.name)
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
    static var description = IntentDescription("默认显示最近刷新的车辆。")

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
            .description("查看门锁、续航、油电与胎压")
            .supportedFamilies([.systemSmall, .systemMedium])
    }

    private func makeConfiguration() -> some WidgetConfiguration {
        #if canImport(AppIntents)
        if #available(iOS 17.0, *) {
            return AppIntentConfiguration(
                kind: SnapshotStore.widgetKind,
                intent: SelectCarIntent.self,
                provider: ConfigurableSnapshotProvider()
            ) { entry in
                CarStatusWidgetView(entry: entry)
            }
        }
        #endif
        return StaticConfiguration(kind: SnapshotStore.widgetKind, provider: LegacySnapshotProvider()) { entry in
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
        .privacySensitive(entry.snapshot != nil)
        .widgetURL(entry.snapshot.flatMap { $0.demo ? nil : URL(string: "cherycar://car/\($0.id)") })
        .widgetBackground(Theme.card)
    }
}
