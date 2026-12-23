import CheryVehicleSDK
import SwiftUI
import UIKit
import WebKit

/// 首页展车舞台。车型识别始终使用车辆原名。
struct VehicleStageView: View {
    var vehicleName: String = ""
    var bodyStyle: CarBodyStyle = .suv
    var paintFinish: CarPaintFinish = .glacierSilver
    let locked: Bool?
    let engineOn: Bool?
    let acOn: Bool?
    let isDark: Bool
    let resetTrigger: Int
    /// 开屏动画退场后置为 `true`，此时触发 3D 车辆驶入屏幕中央的入场动画。
    var stageReady: Bool = true
    /// SDK `VehicleHealth.normalize` 产出的四轮胎压条目（顺序：左前/右前/左后/右后），
    /// 直接标在 3D 车模对应车轮外侧。
    var tyres: [JSON] = []
    var showTyreBadges: Bool = true

    private static let showroomBundleURL: URL? = Bundle.main.url(
        forResource: "index",
        withExtension: "html",
        subdirectory: "ShowroomWeb"
    )

    private var usesArrizoWebShowroom: Bool {
        Self.showroomBundleURL != nil && VehicleVisualStore.isArrizo8(vehicleName)
    }

    var body: some View {
        ZStack {
            // 深色模式下车后极淡的展厅顶光晕，确保车身与底色层次分明
            if isDark {
                RadialGradient(
                    colors: [
                        Color.white.opacity(0.08),
                        Theme.accent.opacity(0.05),
                        Color.clear,
                    ],
                    center: .center,
                    startRadius: 12,
                    endRadius: 170
                )
            }

            // 常驻 WebGL 展台层（永不拆卸也不迁移父视图）：
            // 在切换车型（如 艾瑞泽 8 ↔ 瑞虎 8 PLUS）或切 Tab 时 0ms 秒切，彻底消除闪白与二次加载。
            if let indexURL = Self.showroomBundleURL {
                ShowroomStageWebView(
                    indexURL: indexURL,
                    paintFinish: paintFinish,
                    isDark: isDark,
                    resetTrigger: resetTrigger,
                    stageReady: stageReady,
                    isVisible: usesArrizoWebShowroom,
                    tyres: tyres,
                    showTyreBadges: showTyreBadges
                )
                .opacity(usesArrizoWebShowroom ? 1 : 0)
                .allowsHitTesting(usesArrizoWebShowroom)
            }

            if !usesArrizoWebShowroom {
                CarSceneView(
                    vehicleName: vehicleName,
                    bodyStyle: bodyStyle,
                    paintFinish: paintFinish,
                    locked: locked,
                    engineOn: engineOn,
                    acOn: acOn,
                    isDark: isDark,
                    resetTrigger: resetTrigger,
                    stageReady: stageReady,
                    tyres: tyres,
                    showTyreBadges: showTyreBadges
                )
            }
        }
        .contentShape(Rectangle())
    }
}

/// 只在舞台命中的触摸序列内让祖先滚动视图等待。每次识别按当前层级建立依赖，
/// 宿主切换或移除后，父层不保留对旧舞台的依赖。
@MainActor
final class VehicleStageDrag: NSObject, UIGestureRecognizerDelegate {
    let pan = UIPanGestureRecognizer()

    override init() {
        super.init()
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        pan.delegate = self
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        guard let stage = gestureRecognizer.view, let scroll = other.view as? UIScrollView,
              other === scroll.panGestureRecognizer else { return false }
        return stage.isDescendant(of: scroll)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        // 允许 WebKit 内部手势继续传递指针事件，也允许同一 SCNView 上的双指缩放。
        guard let stage = gestureRecognizer.view else { return false }
        return other.view?.isDescendant(of: stage) == true
    }
}

// MARK: - 主屏直嵌 WebGL 3D 展车台（全局单例预热池，开屏期间后台解码 0ms 秒现）

/// 全局常驻 WebGL 3D 展台管理器：
/// 在 App 启动第一帧即挂载到隐藏预热宿主，在开屏动画播放期间完成 `model-viewer` 与 24MB `arrizo8.glb` 解码与着色器编译；
/// 进入首页或切换底部 Tab 返回首页时直接复用同一个已渲染好的 `WKWebView`，零等待、零进度条。
@MainActor
final class ShowroomWebStagePool: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = ShowroomWebStagePool()

    private(set) var webView: WKWebView?
    private var schemeHandler: ShowroomSchemeHandler?
    private weak var warmHostView: UIView?
    private weak var activeHostView: UIView?

    private var isReady = false
    private var hasPlayedInitialArrival = false
    private var pendingArrival = false

    private var pendingPaint = "glacier_silver"
    private var pendingTheme = "dark"
    private var pendingTyresJSON = "[]"
    private var pendingShowTyres = true

    private var appliedPaint: String?
    private var appliedTheme: String?
    private var appliedTyresSignature: String?

    private override init() {
        super.init()
    }

    func ensureLoaded(indexURL: URL? = nil, paint: String? = nil, theme: String? = nil) {
        if let paint { pendingPaint = paint }
        if let theme { pendingTheme = theme }
        guard webView == nil else { return }

        guard let targetURL = indexURL
            ?? Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "ShowroomWeb") else {
            return
        }

        let handler = ShowroomSchemeHandler(root: targetURL.deletingLastPathComponent())
        schemeHandler = handler

        let controller = WKUserContentController()
        controller.add(self, name: "showroom")

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.setURLSchemeHandler(handler, forURLScheme: "showroom")

        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 393, height: 286), configuration: configuration)
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.scrollView.bouncesZoom = false
        view.scrollView.delaysContentTouches = false
        view.scrollView.canCancelContentTouches = false
        view.scrollView.minimumZoomScale = 1.0
        view.scrollView.maximumZoomScale = 1.0
        view.scrollView.pinchGestureRecognizer?.isEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsBackForwardNavigationGestures = false
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView = view

        let urlString = "showroom://app/index.html?mode=stage&waitArrival=1&theme=\(pendingTheme)&paint=\(pendingPaint)"
        if let url = URL(string: urlString) {
            view.load(URLRequest(url: url))
        }
    }

    /// 供 RootView 最底层挂载的隐藏预热宿主：让 WebKit 在开屏动画期间以真实 UIWindow 尺寸全速解码 WebGL。
    func attachToWarmHost(_ host: UIView) {
        ensureLoaded()
        warmHostView = host
        guard activeHostView == nil, let webView else { return }
        mount(webView, inside: host)
    }

    /// 首页展台接管已预热好的 WebView（0ms 切入，绝不重建也不重新加载 GLB）。
    func attachToStageHost(_ host: UIView, indexURL: URL) {
        ensureLoaded(indexURL: indexURL)
        let reattached = activeHostView !== host
        activeHostView = host
        guard let webView else { return }
        mount(webView, inside: host)
        if reattached, isReady, hasPlayedInitialArrival {
            // 切 Tab 返回首页时只刷新胎压坐标，保留用户当前视角且绝不打断入场动画
            webView.evaluateJavaScript("window.refreshStageLayout && window.refreshStageLayout();", completionHandler: nil)
        }
    }

    /// 离开首页 Tab 时归还到隐藏预热宿主保活，切回首页瞬间恢复。
    func detachFromStageHost(_ host: UIView) {
        guard activeHostView === host else { return }
        activeHostView = nil
        if let warmHostView, let webView {
            mount(webView, inside: warmHostView)
        }
    }

    private func mount(_ webView: WKWebView, inside host: UIView) {
        if webView.superview !== host {
            webView.removeFromSuperview()
            webView.frame = host.bounds.isEmpty ? CGRect(x: 0, y: 0, width: 393, height: 286) : host.bounds
            host.addSubview(webView)
        } else if !host.bounds.isEmpty, webView.frame != host.bounds {
            webView.frame = host.bounds
        }
    }

    func sync(paint: String, theme: String, tyresJSON: String, showTyres: Bool, stageReady: Bool, isVisible: Bool) {
        syncPaint(paint)
        syncTheme(theme)
        syncTyres(tyresJSON, visible: showTyres)
        if stageReady, isVisible {
            if !hasPlayedInitialArrival {
                hasPlayedInitialArrival = true
                playDriveIn()
            } else if isReady {
                webView?.evaluateJavaScript("window.refreshStageLayout && window.refreshStageLayout();", completionHandler: nil)
            }
        }
    }

    func playDriveIn() {
        guard isReady, let webView else {
            pendingArrival = true
            return
        }
        pendingArrival = false
        webView.evaluateJavaScript("window.playDriveIn && window.playDriveIn();", completionHandler: nil)
    }

    func resetCamera() {
        guard isReady, let webView else { return }
        webView.evaluateJavaScript("window.showroom && window.showroom.resetCamera();", completionHandler: nil)
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if type == "ready" {
            Task { @MainActor in
                self.handleWebReady()
            }
        }
    }

    private func handleWebReady() {
        isReady = true
        syncPaint(pendingPaint, force: true)
        syncTheme(pendingTheme, force: true)
        syncTyres(pendingTyresJSON, visible: pendingShowTyres, force: true)
        if pendingArrival {
            pendingArrival = false
            webView?.evaluateJavaScript("window.playDriveIn && window.playDriveIn();", completionHandler: nil)
        }
    }

    private func syncPaint(_ id: String, force: Bool = false) {
        pendingPaint = id
        guard isReady, let webView, force || appliedPaint != id else { return }
        appliedPaint = id
        webView.evaluateJavaScript("window.setPaint && window.setPaint('\(id)');", completionHandler: nil)
    }

    private func syncTheme(_ theme: String, force: Bool = false) {
        pendingTheme = theme
        guard isReady, let webView, force || appliedTheme != theme else { return }
        appliedTheme = theme
        webView.evaluateJavaScript("window.setStageTheme && window.setStageTheme('\(theme)');", completionHandler: nil)
    }

    private func syncTyres(_ json: String, visible: Bool, force: Bool = false) {
        pendingTyresJSON = json
        pendingShowTyres = visible
        let sig = "\(visible)|\(json)"
        guard isReady, let webView, force || appliedTyresSignature != sig else { return }
        appliedTyresSignature = sig
        let flag = visible ? "true" : "false"
        webView.evaluateJavaScript("window.setTyres && window.setTyres(\(json), \(flag));", completionHandler: nil)
    }
}

/// 挂在 RootView 最底层的不可见预热容器：确保 App 一启动（开屏动画期间）就后台解码好 3D 车模。
struct ShowroomPrewarmHost: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 286))
        host.isUserInteractionEnabled = false
        host.backgroundColor = .clear
        ShowroomWebStagePool.shared.attachToWarmHost(host)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        ShowroomWebStagePool.shared.attachToWarmHost(uiView)
    }
}

private final class StageHostContainerView: UIView {
    // 手势跟随展示宿主，WKWebView 归还预热池时不会带走它。
    let drag = VehicleStageDrag()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        disableAncestorTouchDelay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        disableAncestorTouchDelay()
        for subview in subviews {
            subview.frame = bounds
        }
    }

    /// 取消外层 SwiftUI ScrollView 默认的 ~150ms touchesBegan 延迟，让 3D 车模一触即转不卡壳。
    private func disableAncestorTouchDelay() {
        var ancestor = superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView, scroll.delaysContentTouches {
                scroll.delaysContentTouches = false
            }
            ancestor = current.superview
        }
    }
}

private struct ShowroomStageWebView: UIViewRepresentable {
    let indexURL: URL
    let paintFinish: CarPaintFinish
    let isDark: Bool
    let resetTrigger: Int
    let stageReady: Bool
    let isVisible: Bool
    let tyres: [JSON]
    let showTyreBadges: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> StageHostContainerView {
        let container = StageHostContainerView(frame: .zero)
        container.backgroundColor = .clear
        container.addGestureRecognizer(container.drag.pan)
        context.coordinator.lastResetTrigger = resetTrigger
        return container
    }

    func updateUIView(_ container: StageHostContainerView, context: Context) {
        container.drag.pan.isEnabled = isVisible
        container.isUserInteractionEnabled = isVisible
        ShowroomWebStagePool.shared.attachToStageHost(container, indexURL: indexURL)
        ShowroomWebStagePool.shared.sync(
            paint: paintFinish.rawValue,
            theme: isDark ? "dark" : "light",
            tyresJSON: Self.tyresJSONString(tyres),
            showTyres: showTyreBadges,
            stageReady: stageReady,
            isVisible: isVisible
        )
        if context.coordinator.lastResetTrigger != resetTrigger {
            context.coordinator.lastResetTrigger = resetTrigger
            ShowroomWebStagePool.shared.resetCamera()
        }
    }

    static func dismantleUIView(_ uiView: StageHostContainerView, coordinator: Coordinator) {
        uiView.removeGestureRecognizer(uiView.drag.pan)
        ShowroomWebStagePool.shared.detachFromStageHost(uiView)
    }

    final class Coordinator {
        var lastResetTrigger = 0
    }

    private static let wheelLabels = ["左前", "右前", "左后", "右后"]

    private static func warningTag(for item: JSON, isWarning: Bool) -> String {
        guard isWarning else { return "" }
        let labels: [String] = (item["conditions"].array ?? []).compactMap { cond in
            switch cond.text {
            case "low_pressure": return "低压"
            case "high_pressure": return "高压"
            case "high_temperature": return "高温"
            case "rapid_leak": return "漏气"
            case "sensor_fault": return "传感器故障"
            default: return nil
            }
        }
        if !labels.isEmpty {
            return labels.prefix(2).joined(separator: "·")
        }
        return "异常"
    }

    private static func tyresJSONString(_ tyres: [JSON]) -> String {
        func extractNumber(_ value: JSON) -> Double? {
            if case .number(let n) = value, n.isFinite { return n }
            return nil
        }
        var payload: [[String: Any]] = []
        for idx in 0..<min(4, tyres.count) {
            let item = tyres[idx]
            guard item.object != nil else { continue }
            let pressure: String
            let unit: String
            if let kpa = extractNumber(item["pressure_kpa"]), kpa > 0 {
                pressure = String(format: "%.1f", kpa / 100.0)
                unit = "bar"
            } else {
                pressure = "—"
                unit = ""
            }
            let temp = extractNumber(item["temperature_c"]).map { "\(Int($0.rounded()))°" } ?? ""
            var isWarning = item["status"].text == "warning"
            if case .bool(let flag) = item["warning"] { isWarning = isWarning || flag }
            payload.append([
                "label": wheelLabels[idx],
                "pressure": pressure,
                "unit": unit,
                "temp": temp,
                "warning": isWarning,
                "warnText": warningTag(for: item, isWarning: isWarning),
            ])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }
}

/// 把 App bundle 里的 ShowroomWeb 目录以 `showroom://app/...` 同源提供给 WKWebView（后台读取 + mappedIfSafe 避免阻塞主线程）。
final class ShowroomSchemeHandler: NSObject, WKURLSchemeHandler {
    private let root: URL
    private let ioQueue = DispatchQueue(label: "chery.showroom.scheme", qos: .userInitiated)
    private let lock = NSLock()
    private var stoppedTasks: Set<ObjectIdentifier> = []

    init(root: URL) {
        self.root = root.standardizedFileURL
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask as AnyObject)
        guard let requestURL = urlSchemeTask.request.url else {
            respond(urlSchemeTask, taskID: taskID, status: 400, data: Data(), mime: "text/plain")
            return
        }
        let relative = requestURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fileURL = root
            .appendingPathComponent(relative.isEmpty ? "index.html" : relative)
            .standardizedFileURL
        guard fileURL.path.hasPrefix(root.path + "/") else {
            respond(urlSchemeTask, taskID: taskID, status: 403, data: Data(), mime: "text/plain")
            return
        }
        ioQueue.async { [weak self] in
            guard let self else { return }
            guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
                DispatchQueue.main.async {
                    self.respond(urlSchemeTask, taskID: taskID, status: 404, data: Data(), mime: "text/plain")
                }
                return
            }
            let mime: String
            switch fileURL.pathExtension.lowercased() {
            case "html": mime = "text/html; charset=utf-8"
            case "js", "mjs": mime = "text/javascript; charset=utf-8"
            case "glb": mime = "model/gltf-binary"
            case "gltf": mime = "model/gltf+json"
            case "json": mime = "application/json"
            case "png": mime = "image/png"
            case "jpg", "jpeg": mime = "image/jpeg"
            case "css": mime = "text/css; charset=utf-8"
            default: mime = "application/octet-stream"
            }
            DispatchQueue.main.async {
                self.respond(urlSchemeTask, taskID: taskID, status: 200, data: data, mime: mime)
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask as AnyObject)
        lock.lock()
        stoppedTasks.insert(taskID)
        lock.unlock()
    }

    private func respond(_ task: WKURLSchemeTask, taskID: ObjectIdentifier, status: Int, data: Data, mime: String) {
        lock.lock()
        let wasStopped = stoppedTasks.remove(taskID) != nil
        lock.unlock()
        guard !wasStopped else { return }
        guard let url = task.request.url,
              let response = HTTPURLResponse(
                url: url,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: [
                    "Content-Type": mime,
                    "Content-Length": "\(data.count)",
                    "Cache-Control": "no-store",
                    "Access-Control-Allow-Origin": "*",
                ]
              ) else {
            task.didFailWithError(URLError(.cannotLoadFromNetwork))
            return
        }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
}
