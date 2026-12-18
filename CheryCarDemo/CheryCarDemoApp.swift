import BackgroundTasks
import SwiftUI

@main
struct CheryCarDemoApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var service: CarService

    init() {
        let service = CarService()
        _service = StateObject(wrappedValue: service)
        registerBackgroundRefresh(service: service)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(service)
                .tint(Theme.accent)
                .onOpenURL { service.open($0) }
                .onChange(of: scenePhase) { phase in
                    if phase == .background { service.scheduleBackgroundRefresh() }
                }
        }
    }

    /// 后台刷新只更新小组件快照，不下发任何车辆控制请求。
    private func registerBackgroundRefresh(service: CarService) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: CarService.backgroundTaskID, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let work = Task { @MainActor in
                await service.refreshAll()
                refresh.setTaskCompleted(success: true)
            }
            refresh.expirationHandler = {
                work.cancel()
                refresh.setTaskCompleted(success: false)
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var service: CarService
    @State private var showSplash = !CommandLine.arguments.contains("-nosplash")

    var body: some View {
        ZStack {
            Group {
                switch service.phase {
                case .starting:
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在恢复登录态…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background.ignoresSafeArea())
                case .loggedOut:
                    LoginView()
                case .loggedIn:
                    MainTabView()
                }
            }

            if showSplash {
                CherySplashView {
                    withAnimation(.easeOut(duration: 0.35)) {
                        showSplash = false
                    }
                }
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .overlay(alignment: .bottom) {
            if !showSplash, let notice = service.notice {
                NoticeBar(notice: notice)
                    .allowsHitTesting(false)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 76)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: service.notice)
    }
}

struct NoticeBar: View {
    let notice: Notice

    private var color: Color {
        switch notice.level {
        case .info: return Theme.accent
        case .warn: return Theme.tint(.warn)
        case .error: return Theme.tint(.bad)
        }
    }

    private var icon: String {
        switch notice.level {
        case .info: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(notice.text)
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(color.opacity(0.32)))
        .shadow(color: Theme.cardShadow, radius: 12, y: 4)
    }
}
