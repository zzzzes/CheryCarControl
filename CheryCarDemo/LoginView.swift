import SwiftUI
import UIKit
import WebKit
import CheryVehicleSDK

private struct SliderSheetItem: Identifiable {
    let id = UUID()
    let session: SliderSession
}

struct LoginView: View {
    @EnvironmentObject private var service: CarService

    private enum Mode: String, CaseIterable, Identifiable {
        case password = "账号密码"
        case sms = "短信验证码"
        var id: String { rawValue }
    }

    private enum FocusField: Hashable {
        case phone, password, code
    }

    @AppStorage("lastLoginMode") private var storedMode: String = Mode.password.rawValue
    @State private var phone = ""
    @State private var password = ""
    @State private var code = ""
    @State private var sliderSheet: SliderSheetItem?
    @State private var smsCooldown = 0
    @State private var cooldownTask: Task<Void, Never>?
    @State private var didAutoSubmitCode = false
    @FocusState private var focusedField: FocusField?

    private var modeBinding: Binding<Mode> {
        Binding(
            get: { Mode(rawValue: storedMode) ?? .password },
            set: { storedMode = $0.rawValue }
        )
    }

    private var mode: Mode { Mode(rawValue: storedMode) ?? .password }

    private var phoneValid: Bool {
        phone.count == 11 && phone.allSatisfy(\.isNumber)
    }

    private var codeValid: Bool {
        code.trimmingCharacters(in: .whitespacesAndNewlines).count >= 4
    }

    private var busy: Bool { service.busyAction != nil }
    private var sendingSMS: Bool { service.busyAction == "发送验证码" }
    private var loggingIn: Bool { service.busyAction == "登录" || service.busyAction == "验证码登录" }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.background.ignoresSafeArea()

            // 顶部展厅深蓝光晕
            Theme.heroGradient
                .frame(height: 330)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "car.side.fill")
                        .font(.system(size: 170, weight: .bold))
                        .foregroundStyle(.white.opacity(0.08))
                        .offset(x: 42, y: -16)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.72),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom)
                )
                .ignoresSafeArea(edges: .top)

            ScrollView {
                VStack(spacing: 22) {
                    header
                    formCard
                    demoCard
                    securityFootnote
                }
                .padding(.horizontal, 20)
                .padding(.top, 30)
                .padding(.bottom, 28)
            }
        }
        .sheet(item: $sliderSheet) { item in
            FastSliderCaptchaSheet(session: item.session) { result in
                sliderSheet = nil
                switch result {
                case .success(let completed):
                    Task {
                        let sent = await service.sendSMS(phone: phone, slider: completed)
                        if sent {
                            startSMSCooldown()
                            didAutoSubmitCode = false
                            focusedField = .code
                        }
                    }
                case .failure(let err):
                    if case SliderVerificationError.invalidState = err {
                        // 用户主动取消滑块验证时保持安静，不弹生硬报错
                        return
                    }
                    service.notice = .warn(Self.sliderErrorText(err))
                }
            }
            .presentationDetents([.large])
        }
        .onAppear {
            if mode == .sms { SliderNetworkWarmup.warmUp() }
        }
        .onChange(of: storedMode) { _ in
            if mode == .sms { SliderNetworkWarmup.warmUp() }
        }
        .onChange(of: code) { newValue in
            let digits = newValue.filter(\.isNumber)
            if digits != newValue {
                code = digits
                return
            }
            if digits.count < 6 {
                didAutoSubmitCode = false
            } else if digits.count == 6, phoneValid, !busy, !didAutoSubmitCode {
                didAutoSubmitCode = true
                focusedField = nil
                Task { await service.loginSMS(phone: phone, code: digits) }
            }
        }
        .onDisappear { cooldownTask?.cancel() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "steeringwheel")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text("CHERY CLOUD")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .tracking(1.6)
                    .foregroundStyle(.white.opacity(0.8))
            }
            Text("智联车控")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.white)
            Text("非官方应用 · 仅限本人已授权车辆")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.78))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
    }

    private var formCard: some View {
        VStack(spacing: 16) {
            Picker("登录方式", selection: modeBinding) {
                ForEach(Mode.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)

            FieldBox(icon: "iphone") {
                TextField("11 位奇瑞汽车 App 手机号", text: $phone)
                    .keyboardType(.numberPad)
                    .textContentType(mode == .password ? .username : .telephoneNumber)
                    .focused($focusedField, equals: .phone)
            }

            switch mode {
            case .password:
                FieldBox(icon: "lock") {
                    SecureField("登录密码（免滑块验证）", text: $password)
                        .textContentType(.password)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.go)
                        .onSubmit {
                            guard phoneValid, !password.isEmpty, !busy else { return }
                            focusedField = nil
                            Task { await service.login(phone: phone, password: password) }
                        }
                }
                Button {
                    focusedField = nil
                    Task { await service.login(phone: phone, password: password) }
                } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView().tint(.white) }
                        Text("密码登录（免滑块）")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!phoneValid || password.isEmpty || busy)

                Text("推荐：设置过「奇瑞汽车」App 密码的车主可直接登录，无需拖动滑块；未设密码可切到「短信验证码」。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

            case .sms:
                Button {
                    focusedField = nil
                    requestSMS()
                } label: {
                    HStack(spacing: 8) {
                        if sendingSMS { ProgressView().scaleEffect(0.85) }
                        Label(
                            smsCooldown > 0 ? "重新获取验证码（\(smsCooldown)s）" : "获取短信验证码",
                            systemImage: "message.badge"
                        )
                    }
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(!phoneValid || busy || smsCooldown > 0)

                HStack(spacing: 10) {
                    FieldBox(icon: "number") {
                        TextField("输入短信验证码（6 位自动登录）", text: $code)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                            .textContentType(.oneTimeCode)
                            .focused($focusedField, equals: .code)
                    }
                    Button {
                        focusedField = nil
                        Task { await service.loginSMS(phone: phone, code: code.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    } label: {
                        HStack(spacing: 6) {
                            if loggingIn { ProgressView().tint(.white) }
                            Text("登录")
                        }
                        .frame(width: 72)
                    }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                    .disabled(!phoneValid || !codeValid || busy)
                }

                Text("首次用短信需完成一次奇瑞官方安全滑块；通过后点键盘上方短信验证码即可自动填入并登录。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let busyLabel = service.busyAction {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.75)
                    Text(busyLabel + "…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let notice = service.notice {
                inlineNoticeBanner(notice)
            }
        }
        .card(padding: 18)
    }

    private func inlineNoticeBanner(_ notice: Notice) -> some View {
        let tone: Theme.Tone = {
            switch notice.level {
            case .info: return .ok
            case .warn: return .warn
            case .error: return .bad
            }
        }()
        let icon: String = {
            switch notice.level {
            case .info: return "checkmark.circle.fill"
            case .warn: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            }
        }()
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.tint(tone))
                .padding(.top, 1)
            Text(notice.text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.tint(tone))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.tint(tone).opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private static func sliderErrorText(_ error: Error) -> String {
        if let sliderErr = error as? SliderVerificationError {
            switch sliderErr {
            case .invalidInput: return "手机号格式有误，请检查后重试"
            case .invalidState: return "验证已取消"
            case .untrustedSource: return "验证来源异常，请重试"
            case .failed: return "安全验证加载或校验未通过，请检查网络后重试"
            }
        }
        return "安全验证失败，请检查网络后重试"
    }

    private var demoCard: some View {
        Button {
            Haptics.tap()
            service.startDemo()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 38, height: 38)
                    .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("离线体验")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("使用演示车况预览界面")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .card(padding: 14, radius: 18)
        }
        .buttonStyle(.plain)
    }

    private var securityFootnote: some View {
        Label("登录凭证仅保存在本机", systemImage: "lock.shield")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private func requestSMS() {
        do {
            sliderSheet = SliderSheetItem(session: try SliderSession(phone: phone))
        } catch {
            service.notice = .error("无法创建滑块会话：\(error.localizedDescription)")
        }
    }

    private func startSMSCooldown() {
        cooldownTask?.cancel()
        smsCooldown = 60
        cooldownTask = Task {
            while smsCooldown > 0 && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { smsCooldown = max(0, smsCooldown - 1) }
            }
        }
    }
}

struct FieldBox<Content: View>: View {
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(Theme.elevatedSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.cardStroke))
    }
}

// MARK: - 滑块验证预热与缓存优化（保持真实人工验证，消除首次白屏并显著加快脚本加载）

private enum SliderNetworkWarmup {
    private static let scriptURL = URL(string: "https://turing.captcha.qcloud.com/TJCaptcha.js")!
    private static var warmed = false

    /// 预热 DNS/TLS 连接并让系统 URLCache 提前拉取静态验证码引导脚本，不提交任何验证或绕过流程。
    static func warmUp() {
        guard !warmed else { return }
        warmed = true
        var request = URLRequest(url: scriptURL)
        request.cachePolicy = .returnCacheDataElseLoad
        request.timeoutInterval = 8
        URLSession.shared.dataTask(with: request) { _, _, _ in }.resume()
    }
}

private struct FastSliderCaptchaSheet: View {
    let session: SliderSession
    let completion: (Result<SliderSession, Error>) -> Void

    @State private var reloadToken = UUID()

    var body: some View {
        NavigationStack {
            FastSliderWebView(session: session, reloadToken: reloadToken, completion: completion)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("安全验证")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") {
                            session.cancel()
                            completion(.failure(SliderVerificationError.invalidState))
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            Haptics.tap()
                            reloadToken = UUID()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("重新加载验证")
                    }
                }
        }
    }
}

private final class FastSliderLocalScheme: NSObject, WKURLSchemeHandler {
    static let sourceURL = URL(string: "chery-captcha://local/slider.html")!
    private let htmlData: Data

    init(html: String) {
        self.htmlData = Data(html.utf8)
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard urlSchemeTask.request.url == Self.sourceURL else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let response = URLResponse(
            url: Self.sourceURL,
            mimeType: "text/html",
            expectedContentLength: htmlData.count,
            textEncodingName: "utf-8"
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(htmlData)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

private struct FastSliderWebView: UIViewControllerRepresentable {
    let session: SliderSession
    let reloadToken: UUID
    let completion: (Result<SliderSession, Error>) -> Void

    func makeUIViewController(context: Context) -> FastSliderController {
        FastSliderController(session: session, completion: completion)
    }

    func updateUIViewController(_ controller: FastSliderController, context: Context) {
        controller.reloadIfNeeded(token: reloadToken)
    }

    static func dismantleUIViewController(_ controller: FastSliderController, coordinator: ()) {
        controller.cleanup()
    }
}

@MainActor
private final class FastSliderController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {
    private let session: SliderSession
    private var completion: ((Result<SliderSession, Error>) -> Void)?
    private var webView: WKWebView?
    private var lastReloadToken: UUID?
    private var preparedHTML: String?
    private var timeoutTimer: Timer?

    init(session: SliderSession, completion: @escaping (Result<SliderSession, Error>) -> Void) {
        self.session = session
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        let html: String
        do {
            let page = try session.prepareLightweight(sourceURL: FastSliderLocalScheme.sourceURL)
            html = page["html"].text
            preparedHTML = html
        } catch {
            finish(.failure(error))
            return
        }

        let config = WKWebViewConfiguration()
        // 复用默认缓存池以缓存腾讯滑块静态 JS/CSS 资源，显著加快打开速度
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(FastSliderLocalScheme(html: html), forURLScheme: "chery-captcha")

        let bridgeScript = """
        if(window.top===window){Object.defineProperty(window,'spBridge',{value:{postMessage:function(message){window.webkit.messageHandlers.cherySlider.postMessage(String(message));}},configurable:false});}
        """
        config.userContentController.addUserScript(
            WKUserScript(source: bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        config.userContentController.add(self, name: "cherySlider")

        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.bounces = false
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.topAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        webView = web
        web.load(URLRequest(url: FastSliderLocalScheme.sourceURL))

        timeoutTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.session.cancel()
                self.finish(.failure(SliderVerificationError.invalidState))
            }
        }
    }

    func reloadIfNeeded(token: UUID) {
        if lastReloadToken == nil {
            lastReloadToken = token
            return
        }
        guard lastReloadToken != token else { return }
        lastReloadToken = token
        webView?.load(URLRequest(url: FastSliderLocalScheme.sourceURL))
    }

    func cleanup() {
        if completion != nil {
            completion = nil
            session.cancel()
        }
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        webView?.stopLoading()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "cherySlider")
        webView?.navigationDelegate = nil
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard completion != nil,
              message.name == "cherySlider",
              message.frameInfo.isMainFrame,
              let url = message.frameInfo.request.url,
              url == FastSliderLocalScheme.sourceURL,
              let text = message.body as? String
        else { return }
        do {
            let result = try session.acceptMessage(text, sourceURL: url)
            if result == "verified" {
                finish(.success(session))
            } else if result == "cancelled" {
                finish(.failure(SliderVerificationError.invalidState))
            }
        } catch {
            session.cancel()
            finish(.failure(error))
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.targetFrame?.isMainFrame == false {
            decisionHandler(navigationAction.request.url?.scheme == "https" ? .allow : .cancel)
            return
        }
        decisionHandler(navigationAction.request.url == FastSliderLocalScheme.sourceURL ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        session.cancel()
        finish(.failure(error))
    }

    private func finish(_ result: Result<SliderSession, Error>) {
        guard let callback = completion else { return }
        completion = nil
        cleanup()
        callback(result)
    }
}
