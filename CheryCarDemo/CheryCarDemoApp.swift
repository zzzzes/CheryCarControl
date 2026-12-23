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
        CarSceneView.warmUpSharedTextures()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(service)
                .tint(Theme.accent)
                .onOpenURL { service.open($0) }
                .onChange(of: scenePhase) { phase in
                    switch phase {
                    case .background:
                        service.scheduleBackgroundRefresh()
                    case .active:
                        // 回前台时按需刷新车况（内部 90 秒节流），避免只靠下拉刷新。
                        Task { await service.refreshIfStale() }
                    default:
                        break
                    }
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
                let ok = await service.performBackgroundRefresh()
                refresh.setTaskCompleted(success: ok)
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
    @AppStorage("appThemeMode") private var themeMode: String = "system"
    @AppStorage(SplashStyle.storageKey) private var splashStyleRaw: String = SplashStyle.arrizo8.rawValue
    @State private var showSplash = !CommandLine.arguments.contains("-nosplash")

    private var effectiveSplashStyle: SplashStyle {
        SplashStyle.launchOverride() ?? SplashStyle(rawValue: splashStyleRaw) ?? .arrizo8
    }

    private var preferredScheme: ColorScheme? {
        switch themeMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some View {
        ZStack {
            // App 一启动就在底层隐藏预热 WebGL 3D 车模：开屏动画播放的 ~2.2 秒内完成 24MB 模型解码与着色器编译，
            // 开屏退场瞬间 0ms 直接无缝开进屏幕中央，不再出现加载进度条或等待动画。
            ShowroomPrewarmHost()
                .frame(width: 393, height: 274)
                .opacity(0.02)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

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
                    MainTabView(stageReady: !showSplash)
                }
            }

            if showSplash {
                CherySplashView(style: effectiveSplashStyle) {
                    withAnimation(.easeOut(duration: 0.35)) {
                        showSplash = false
                    }
                }
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .preferredColorScheme(preferredScheme)
        // 未登录阶段的提示条（登录页/恢复中）；登录后由 MainTabView 在悬浮底栏上方统一承载。
        // 这样导航栈页面（车辆/我的）不会被顶部提示条盖住自定义大标题。
        .overlay(alignment: .bottom) {
            if !showSplash, service.phase != .loggedIn, let notice = service.notice {
                NoticeBar(notice: notice)
                    .allowsHitTesting(false)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 34)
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
