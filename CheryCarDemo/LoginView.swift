import SwiftUI
import CheryVehicleSDK

struct LoginView: View {
    @EnvironmentObject private var service: CarService

    private enum Mode: String, CaseIterable, Identifiable {
        case sms = "短信验证码"
        case password = "账号密码"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .sms
    @State private var phone = ""
    @State private var password = ""
    @State private var code = ""
    @State private var slider: SliderSession?
    @State private var showSlider = false
    @State private var smsCooldown = 0
    @State private var cooldownTask: Task<Void, Never>?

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
                NavigationStack {
                    SliderCaptchaView(session: slider) { result in
                        showSlider = false
                        switch result {
                        case .success(let completed):
                            Task {
                                await service.sendSMS(phone: phone, slider: completed)
                                if service.notice?.level == .info {
                                    startSMSCooldown()
                                }
                            }
                        case .failure(let err):
                            service.notice = .warn("滑块验证未完成：\(err.localizedDescription)")
                        }
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("安全验证")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showSlider = false }
                        }
                    }
                }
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
            Text("非官方社区 SDK 演示 · 仅限本人已授权车辆")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.78))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
    }

    private var formCard: some View {
        VStack(spacing: 16) {
            Picker("登录方式", selection: $mode) {
                ForEach(Mode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            FieldBox(icon: "iphone") {
                TextField("11 位手机号", text: $phone)
                    .keyboardType(.numberPad)
                    .textContentType(.telephoneNumber)
            }

            switch mode {
            case .password:
                FieldBox(icon: "lock") {
                    SecureField("登录密码", text: $password)
                        .textContentType(.password)
                }
                Button {
                    Task { await service.login(phone: phone, password: password) }
                } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView().tint(.white) }
                        Text("登录车库")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!phoneValid || password.isEmpty || busy)

            case .sms:
                Button {
                    requestSMS()
                } label: {
                    HStack(spacing: 8) {
                        if sendingSMS { ProgressView().scaleEffect(0.85) }
                        Label(
                            smsCooldown > 0 ? "重新获取验证码（\(smsCooldown)s）" : "滑块验证并获取短信验证码",
                            systemImage: "message.badge"
                        )
                    }
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(!phoneValid || busy || smsCooldown > 0)

                HStack(spacing: 10) {
                    FieldBox(icon: "number") {
                        TextField("4–6 位短信验证码", text: $code)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                            .textContentType(.oneTimeCode)
                    }
                    Button {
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
            }

            if let busyLabel = service.busyAction {
                Text(busyLabel + "…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card(padding: 18)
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
                    Text("无需账号 · 进入离线演示模式")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("体验 3D 展车、车控联动、胎压与小组件预览")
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
        VStack(alignment: .leading, spacing: 8) {
            Label("密码不落盘，登录后仅将 Token 存入系统 Keychain", systemImage: "lock.shield")
            Label("每条车控指令均在发出前本地留痕，异常超时不重复下发", systemImage: "hand.tap")
        }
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
