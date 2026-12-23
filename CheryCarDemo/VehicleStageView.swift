import PhotosUI
import CheryVehicleSDK
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import WebKit

/// 无边框悬浮展车舞台：直接融入页面顶部的极简画布，无多余矩形卡片框和杂乱遮罩。
struct VehicleStageView: View {
    let visual: VehicleVisual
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
    let onCustomize: () -> Void
    let onReset: () -> Void

    private static let showroomBundleURL: URL? = Bundle.main.url(
        forResource: "index",
        withExtension: "html",
        subdirectory: "ShowroomWeb"
    )

    private var usesArrizoWebShowroom: Bool {
        guard case .default3D = visual, Self.showroomBundleURL != nil else { return false }
        return VehicleVisualStore.isArrizo8(vehicleName)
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
                switch visual {
                case .default3D:
                    CarSceneView(
                        customModelURL: nil,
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
                case .customUSDZ(let url):
                    CarSceneView(
                        customModelURL: url,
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
                case .turntable(let urls):
                    Turntable360View(urls: urls, resetTrigger: resetTrigger)
                        .padding(.horizontal, 14)
                case .singlePhoto(let url, let isCutout):
                    SingleCarPhotoView(url: url, isCutout: isCutout, isDark: isDark)
                }
            }
        }
        .contentShape(Rectangle())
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
    override func layoutSubviews() {
        super.layoutSubviews()
        for subview in subviews {
            subview.frame = bounds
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
        context.coordinator.lastResetTrigger = resetTrigger
        ShowroomWebStagePool.shared.attachToStageHost(container, indexURL: indexURL)
        ShowroomWebStagePool.shared.sync(
            paint: paintFinish.rawValue,
            theme: isDark ? "dark" : "light",
            tyresJSON: Self.tyresJSONString(tyres),
            showTyres: showTyreBadges,
            stageReady: stageReady,
            isVisible: isVisible
        )
        return container
    }

    func updateUIView(_ container: StageHostContainerView, context: Context) {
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

// MARK: - 360° 环拍真车帧序列视图

private struct Turntable360View: View {
    let urls: [URL]
    let resetTrigger: Int

    @State private var images: [UIImage] = []
    @State private var index: Int = 0
    @State private var dragStartIndex: Int = 0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                if images.indices.contains(index) {
                    Image(uiImage: images[index])
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if images.count > 1 {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.left.and.right")
                            .font(.system(size: 9, weight: .bold))
                        Text("360° · \(Int(Double(index) / Double(images.count) * 360))°")
                            .font(Theme.numeric(10, .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.42), in: Capsule())
                    .padding(.bottom, 8)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        guard images.count > 1 else { return }
                        let stepWidth = max(6, geo.size.width / CGFloat(images.count))
                        let delta = Int((value.translation.width / stepWidth).rounded())
                        let count = images.count
                        index = ((dragStartIndex - delta) % count + count) % count
                    }
                    .onEnded { _ in
                        dragStartIndex = index
                    }
            )
            .onTapGesture(count: 2) {
                index = 0
                dragStartIndex = 0
            }
        }
        .onChange(of: resetTrigger) { _ in
            index = 0
            dragStartIndex = 0
        }
        .task(id: urls) {
            let loaded = await Task.detached(priority: .userInitiated) {
                urls.compactMap { UIImage(contentsOfFile: $0.path) }
            }.value
            images = loaded
            index = 0
            dragStartIndex = 0
        }
    }
}

// MARK: - 单张爱车视图（AI 抠图透明悬浮 + 柔和接触阴影 / 常规实拍）

private struct SingleCarPhotoView: View {
    let url: URL
    let isCutout: Bool
    let isDark: Bool
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    if isCutout {
                        // 棚拍级悬浮展示：透明抠图主体 + 底部柔和椭圆接地阴影
                        ZStack(alignment: .bottom) {
                            Ellipse()
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            Color.black.opacity(isDark ? 0.58 : 0.24),
                                            Color.black.opacity(isDark ? 0.22 : 0.08),
                                            Color.clear,
                                        ],
                                        center: .center,
                                        startRadius: 8,
                                        endRadius: geo.size.width * 0.36
                                    )
                                )
                                .frame(width: geo.size.width * 0.72, height: 34)
                                .offset(y: -4)

                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: geo.size.width * 0.88, maxHeight: geo.size.height * 0.90)
                                .padding(.bottom, 12)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width - 28, height: geo.size.height)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task(id: url) {
            image = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: url.path)
            }.value
        }
    }
}

// MARK: - 自定义爱车外观选择弹窗

private struct MovieTransferable: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("car-spin-\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: temp)
            return Self(url: temp)
        }
    }
}

struct VehicleVisualPickerSheet: View {
    let car: Car
    @Binding var visual: VehicleVisual
    @Binding var bodyStyle: CarBodyStyle
    @Binding var paintFinish: CarPaintFinish

    @EnvironmentObject private var service: CarService
    @Environment(\.dismiss) private var dismiss
    @State private var nameInput = ""
    @State private var nameSavedHint = false
    @State private var selectedVideo: PhotosPickerItem?
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var autoCutout = true
    @State private var showUSDZImporter = false
    @State private var busyMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    customNameCard
                    infoBanner
                    builtIn3DCustomizerCard

                    // 1. 绕车短视频 → 360° 真车转盘
                    PhotosPicker(selection: $selectedVideo, matching: .videos, photoLibrary: .shared()) {
                        optionCard(
                            icon: "video.badge.waveform.fill",
                            tone: .accent,
                            badge: "推荐 · 真车360°",
                            title: "导入绕车视频（自动生成 360° 转动）",
                            detail: "拿手机绕真车平拍一圈（5–10 秒），本机自动抽取 36 帧，手指滑动即可 360° 旋转你的爱车。"
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(busyMessage != nil)

                    // 2. 爱车照片（单张 AI 自动抠图变棚拍悬浮真车 / 多张环拍 360°）
                    VStack(spacing: 10) {
                        PhotosPicker(
                            selection: $selectedPhotos,
                            maxSelectionCount: 36,
                            matching: .images,
                            photoLibrary: .shared()
                        ) {
                            optionCard(
                                icon: "photo.on.rectangle.angled",
                                tone: .ok,
                                badge: "AI 抠图 / 多图360°",
                                title: "导入爱车照片（1–36 张）",
                                detail: "选 1 张可自动 AI 去背景变成悬浮棚拍车图；按顺序选多张环拍图支持左右 360° 旋转。"
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(busyMessage != nil)

                        if #available(iOS 17.0, *) {
                            Toggle("单张照片自动 AI 抠图去背景（像官方棚拍车图）", isOn: $autoCutout)
                                .font(.system(size: 12.5, weight: .medium))
                                .tint(Theme.accent)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }

                    // 3. 3D 模型 (.usdz)
                    Button {
                        showUSDZImporter = true
                    } label: {
                        optionCard(
                            icon: "cube.transparent.fill",
                            tone: .warn,
                            badge: "全向无死角 3D",
                            title: "导入真车 3D 模型（.usdz）",
                            detail: "导入 Polycam / Scaniverse / Apple 物体扫描的 .usdz，支持 360° 水平 + 俯仰 + 双指缩放。"
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(busyMessage != nil)

                    if let busyMessage {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(busyMessage).font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: 12, radius: 14)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.tint(.bad))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Theme.tint(.bad).opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    }

                    if visual != .default3D {
                        Button(role: .destructive) {
                            VehicleVisualStore.clear(for: car.vin)
                            visual = .default3D
                            dismiss()
                        } label: {
                            Label("恢复内置 3D 模型", systemImage: "arrow.uturn.backward")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Theme.tint(.bad).opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("自定义爱车外观")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .fileImporter(
                isPresented: $showUSDZImporter,
                allowedContentTypes: [.usdz],
                allowsMultipleSelection: false
            ) { result in
                handleUSDZImport(result)
            }
            .onChange(of: selectedVideo) { item in
                guard let item else { return }
                Task { await handleVideoSelection(item) }
            }
            .onChange(of: selectedPhotos) { items in
                guard !items.isEmpty else { return }
                Task { await handlePhotoSelection(items) }
            }
            .onAppear {
                nameInput = service.displayName(for: car)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var customNameCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("车辆显示名称", systemImage: "pencil.line")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if service.hasCustomName(for: car) {
                    Button("恢复默认") {
                        Haptics.tap()
                        service.setCustomName("", for: car)
                        nameInput = service.displayName(for: car)
                        nameSavedHint = false
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                TextField("例如：我的艾瑞泽 8", text: $nameInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.cardStroke))
                    .submitLabel(.done)
                    .onSubmit { saveCustomName() }

                Button {
                    saveCustomName()
                } label: {
                    Text(nameSavedHint ? "已保存" : "保存")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(nameSavedHint ? Theme.tint(.ok) : Theme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Text("按 VIN 独立保存在本机，并同步到桌面小组件；自定义名称不会影响 3D 车模识别。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .card(padding: 14, radius: 16)
    }

    private func saveCustomName() {
        Haptics.tap()
        service.setCustomName(nameInput, for: car)
        nameInput = service.displayName(for: car)
        nameSavedHint = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            nameSavedHint = false
        }
    }

    private var usesArrizo8Model: Bool {
        VehicleVisualStore.isArrizo8(car.name) || VehicleVisualStore.isArrizo8(car.raw["vehicleName"].text)
    }

    private var builtIn3DCustomizerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("内置 3D 车模造型与车漆", systemImage: "car.side.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Text(usesArrizo8Model ? "艾瑞泽 8 实车模型" : "参数化光滑曲面")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if usesArrizo8Model {
                VStack(alignment: .leading, spacing: 4) {
                    Label("内置 2024 款 1.6T 智版外观 · 钻石银车漆 / 黑色内饰", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.accent)
                    Text("车模：Ddiaz Design（Sketchfab）· CC BY-NC-SA 4.0，仅供个人非商业演示")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            } else {
                Picker("车身造型", selection: $bodyStyle) {
                    ForEach(CarBodyStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: bodyStyle) { newStyle in
                    VehicleVisualStore.saveBodyStyle(newStyle, for: car.vin)
                    Haptics.tap()
                }
            }

            HStack(spacing: 10) {
                ForEach(CarPaintFinish.allCases) { paint in
                    let selected = paintFinish == paint
                    Button {
                        paintFinish = paint
                        VehicleVisualStore.savePaint(paint, for: car.vin)
                        Haptics.tap()
                    } label: {
                        VStack(spacing: 5) {
                            Circle()
                                .fill(Color(uiColor: paint.uiColor(isDark: false)))
                                .frame(width: 28, height: 28)
                                .overlay(
                                    Circle().strokeBorder(
                                        selected ? Theme.accent : Theme.cardStroke,
                                        lineWidth: selected ? 2.5 : 1
                                    )
                                )
                                .shadow(color: selected ? Theme.accent.opacity(0.35) : .clear, radius: 4)
                            Text(paint.displayName)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Theme.accent : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .card(padding: 14, radius: 16)
    }

    private var infoBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("当前外观：\(visual.badgeText)")
                    .font(.system(size: 13, weight: .semibold))
                Text("单张车照开启「自动 AI 抠图」后会去除杂乱背景悬浮呈现；要 360° 转动请导入绕车视频或 .usdz 模型。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .card(padding: 12, radius: 14)
    }

    private func optionCard(icon: String, tone: Theme.Tone, badge: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.tint(tone))
                .frame(width: 42, height: 42)
                .background(Theme.tint(tone).opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.tint(tone))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.tint(tone).opacity(0.13), in: Capsule())
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: 14, radius: 16)
    }

    private func handleVideoSelection(_ item: PhotosPickerItem) async {
        busyMessage = "正在从绕车视频提取 360° 画面帧…"
        errorMessage = nil
        defer {
            busyMessage = nil
            selectedVideo = nil
        }
        do {
            guard let movie = try await item.loadTransferable(type: MovieTransferable.self) else {
                throw VehicleVisualStore.StoreError.invalidVideo
            }
            defer { try? FileManager.default.removeItem(at: movie.url) }
            let saved = try await VehicleVisualStore.saveTurntableVideo(from: movie.url, for: car.vin)
            visual = saved
            Haptics.success()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            Haptics.failure()
        }
    }

    private func handlePhotoSelection(_ items: [PhotosPickerItem]) async {
        busyMessage = items.count == 1 && autoCutout ? "正在 AI 抠图并生成悬浮真车…" : "正在导入 \(items.count) 张照片…"
        errorMessage = nil
        defer {
            busyMessage = nil
            selectedPhotos = []
        }
        do {
            var images: [UIImage] = []
            for item in items {
                if let data = try await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    images.append(img)
                }
            }
            let vin = car.vin
            let useCutout = autoCutout
            let saved = try await Task.detached(priority: .userInitiated) {
                try VehicleVisualStore.savePhotos(images, for: vin, autoCutout: useCutout)
            }.value
            visual = saved
            Haptics.success()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            Haptics.failure()
        }
    }

    private func handleUSDZImport(_ result: Result<[URL], Error>) {
        errorMessage = nil
        guard let url = try? result.get().first else {
            if case .failure(let err) = result {
                errorMessage = "导入 3D 模型失败：\(err.localizedDescription)"
                Haptics.failure()
            }
            return
        }
        let vin = car.vin
        busyMessage = "正在导入 3D 模型…"
        Task {
            defer { busyMessage = nil }
            do {
                let saved = try await Task.detached(priority: .userInitiated) {
                    try VehicleVisualStore.saveUSDZ(from: url, for: vin)
                }.value
                visual = saved
                Haptics.success()
                dismiss()
            } catch {
                errorMessage = "导入 3D 模型失败：\(error.localizedDescription)"
                Haptics.failure()
            }
        }
    }
}
