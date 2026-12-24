import SwiftUI
import CheryVehicleSDK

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
    @State private var slider: SliderSession?
    @State private var showSlider = false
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
        .sheet(isPresented: $showSlider) {
            if let slider {
                SliderCaptchaView(session: slider) { result in
                    showSlider = false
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
                .ignoresSafeArea()
            }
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
            slider = try SliderSession(phone: phone)
            showSlider = true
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
