import SwiftUI

/// 开启动画主题：默认提供专属 ARRIZO 8（艾瑞泽 8）光影开机动画，同时保留奇瑞品牌经典开场。
enum SplashStyle: String, CaseIterable, Identifiable {
    case arrizo8 = "arrizo8"
    case chery = "chery"

    static let storageKey = "appSplashStyle"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .arrizo8: return "ARRIZO 8"
        case .chery: return "CHERY 品牌"
        }
    }

    /// 解析命令行 `-splash <style>` 覆盖参数，便于调试与截图对比。
    static func launchOverride(arguments: [String] = CommandLine.arguments) -> SplashStyle? {
        guard let idx = arguments.firstIndex(of: "-splash"),
              arguments.indices.contains(idx + 1)
        else { return nil }
        let raw = arguments[idx + 1].lowercased()
        switch raw {
        case "arrizo8", "arrizo", "arrzio8", "arrzio", "a8":
            return .arrizo8
        case "chery", "brand":
            return .chery
        default:
            return nil
        }
    }
}

/// 统一开启动画入口，支持 ARRIZO 8 专属光影开场与 CHERY 经典品牌开场。
struct CherySplashView: View {
    var style: SplashStyle = .arrizo8
    var allowHoldFlag: Bool = true
    let onFinish: () -> Void

    var body: some View {
        switch style {
        case .arrizo8:
            Arrizo8SplashContent(allowHoldFlag: allowHoldFlag, onFinish: onFinish)
        case .chery:
            CheryBrandSplashContent(allowHoldFlag: allowHoldFlag, onFinish: onFinish)
        }
    }
}

// MARK: - ARRIZO 8（艾瑞泽 8）专属光影开场动画

/// 艾瑞泽 8 专属开场动画：
/// 1. 深空曜石展厅亮起冷冽极光蓝氛围光场，贯穿式极光迎宾灯带自中心向两侧展开
/// 2. 溜背轿跑流光轮廓线沿引擎盖至尾翼一气呵成勾勒成型
/// 3. 两侧羽翼式矩阵迎宾灯组逐级点亮，宽体几何拉丝金属 `ARRIZO 8` 主标浮现定格
/// 4. 45° 镜面金属扫光掠过字标并伴随灯带微脉冲，随后轻推淡出进入爱车驾驶舱
private struct Arrizo8SplashContent: View {
    let allowHoldFlag: Bool
    let onFinish: () -> Void

    @State private var bgGlow: CGFloat = 0
    @State private var lightBarProgress: CGFloat = 0
    @State private var silhouetteProgress: CGFloat = 0
    @State private var wingSegmentsProgress: CGFloat = 0
    @State private var wordmarkOpacity: Double = 0
    @State private var wordmarkScale: CGFloat = 0.94
    @State private var wordmarkOffsetY: CGFloat = 10
    @State private var captionOpacity: Double = 0
    @State private var sheenOffset: CGFloat = -1.35
    @State private var pulseBoost: CGFloat = 0
    @State private var exiting = false

    var body: some View {
        ZStack {
            // 1. 极夜曜石底色 + 极光蓝/铂银双层展厅聚光
            Color(red: 0.035, green: 0.043, blue: 0.063)
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    Color(red: 0.16, green: 0.36, blue: 0.86).opacity(0.36 * bgGlow),
                    Color(red: 0.10, green: 0.18, blue: 0.42).opacity(0.24 * bgGlow),
                    Color(red: 0.035, green: 0.043, blue: 0.063).opacity(0.0),
                ],
                center: UnitPoint(x: 0.5, y: 0.46),
                startRadius: 10,
                endRadius: 340
            )
            .ignoresSafeArea()

            RadialGradient(
                colors: [
                    Color.white.opacity(0.11 * bgGlow),
                    Color(red: 0.55, green: 0.75, blue: 1.0).opacity(0.06 * bgGlow),
                    Color.clear,
                ],
                center: UnitPoint(x: 0.5, y: 0.50),
                startRadius: 4,
                endRadius: 170
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 16) {
                    // 2. 艾瑞泽 8 溜背轿跑流光轮廓线
                    Arrizo8FastbackSilhouette(progress: silhouetteProgress)
                        .frame(width: 248, height: 54)
                        .padding(.bottom, 2)

                    // 3. 宽体几何拉丝金属 ARRIZO 8 主字标 + 45° 镜面扫光
                    Arrizo8WideWordmark()
                        .frame(width: 304, height: 34)
                        .overlay {
                            GeometryReader { geo in
                                LinearGradient(
                                    colors: [.clear, .white.opacity(0.70), .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: 78)
                                .rotationEffect(.degrees(22))
                                .offset(x: sheenOffset * geo.size.width)
                            }
                            .mask {
                                Arrizo8WideWordmark()
                                    .frame(width: 304, height: 34)
                            }
                            .allowsHitTesting(false)
                        }
                        .scaleEffect(wordmarkScale)
                        .opacity(wordmarkOpacity)
                        .offset(y: wordmarkOffsetY)

                    // 4. 极光映晖贯穿式迎宾灯带 + 两侧羽翼矩阵灯组
                    Arrizo8AuroraLightBar(
                        barProgress: lightBarProgress,
                        wingProgress: wingSegmentsProgress,
                        pulseBoost: pulseBoost
                    )
                    .frame(width: 296, height: 26)
                    .padding(.top, 2)

                    // 5. 克制的 CHERY 品牌徽标与中文副标
                    HStack(spacing: 10) {
                        CheryAuthenticEmblem()
                            .frame(width: 34, height: 14)
                            .opacity(0.76)

                        Rectangle()
                            .fill(Color.white.opacity(0.24))
                            .frame(width: 1, height: 10)

                        Text("艾瑞泽 8")
                            .font(.system(size: 11.5, weight: .medium))
                            .tracking(4.5)
                            .foregroundStyle(Color.white.opacity(0.66))
                    }
                    .padding(.top, 10)
                    .opacity(captionOpacity)
                    .offset(y: (1 - captionOpacity) * 6)
                }
                .scaleEffect(exiting ? 1.05 : 1.0)
                .opacity(exiting ? 0 : 1)

                Spacer()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finishNow() }
        .task { await runChoreography() }
    }

    private func runChoreography() async {
        // 阶段 1：展厅极光氛围渐亮 + 贯穿式迎宾灯带自中心向两侧疾驰点亮
        withAnimation(.easeOut(duration: 0.55)) {
            bgGlow = 1.0
        }
        withAnimation(.easeOut(duration: 0.56)) {
            lightBarProgress = 1.0
        }
        try? await Task.sleep(for: .milliseconds(140))

        // 阶段 2：溜背轿跑流光轮廓线从车头流淌至车尾
        withAnimation(.easeInOut(duration: 0.70)) {
            silhouetteProgress = 1.0
        }
        try? await Task.sleep(for: .milliseconds(210))

        // 阶段 3：两侧羽翼矩阵灯组逐级展开
        withAnimation(.easeOut(duration: 0.36)) {
            wingSegmentsProgress = 1.0
        }
        try? await Task.sleep(for: .milliseconds(80))

        // 阶段 4：ARRIZO 8 宽体金属主标浮现回弹定格
        withAnimation(.spring(response: 0.54, dampingFraction: 0.84)) {
            wordmarkOpacity = 1.0
            wordmarkScale = 1.0
            wordmarkOffsetY = 0
        }
        try? await Task.sleep(for: .milliseconds(340))

        // 阶段 5：品牌副标淡入 + 镜面扫光掠过 + 灯带高光脉冲
        withAnimation(.easeOut(duration: 0.36)) {
            captionOpacity = 1.0
        }
        try? await Task.sleep(for: .milliseconds(120))
        withAnimation(.easeInOut(duration: 0.72)) {
            sheenOffset = 1.65
        }
        withAnimation(.easeInOut(duration: 0.34)) {
            pulseBoost = 1.0
        }
        try? await Task.sleep(for: .milliseconds(360))
        withAnimation(.easeOut(duration: 0.42)) {
            pulseBoost = 0.25
        }

        if allowHoldFlag, CommandLine.arguments.contains("-splash") { return }

        try? await Task.sleep(for: .milliseconds(680))
        finishNow()
    }

    private func finishNow() {
        guard !exiting else { return }
        withAnimation(.easeIn(duration: 0.28)) {
            exiting = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            onFinish()
        }
    }
}

/// 艾瑞泽 8 溜背轿跑流光轮廓（车头引擎盖 → 大倾角 A 柱 → 溜背车顶 → 微微上翘鸭尾 + 侧身腰线）。
private struct Arrizo8FastbackSilhouette: View {
    let progress: CGFloat

    var body: some View {
        ZStack {
            // 柔和极光蓝外发光轨迹
            Arrizo8RooflineShape()
                .trim(from: 0, to: progress)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 0.32, green: 0.62, blue: 1.0).opacity(0.0),
                            Color(red: 0.42, green: 0.72, blue: 1.0).opacity(0.75),
                            Color.white.opacity(0.85),
                            Color(red: 0.32, green: 0.62, blue: 1.0).opacity(0.25),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
                )
                .blur(radius: 5.5)

            // 锐利银白主轮廓线
            Arrizo8RooflineShape()
                .trim(from: 0, to: progress)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.08),
                            Color(white: 0.86),
                            Color.white,
                            Color(red: 0.72, green: 0.86, blue: 1.0).opacity(0.82),
                            Color.white.opacity(0.18),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                )

            // 侧身俯冲腰线（在车顶勾勒后段淡出成形）
            Arrizo8ShoulderCreaseShape()
                .trim(from: 0, to: max(0, min(1, (progress - 0.18) / 0.82)))
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.0),
                            Color(red: 0.66, green: 0.82, blue: 1.0).opacity(0.55),
                            Color.white.opacity(0.15),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 1.1, lineCap: .round)
                )
        }
    }
}

private struct Arrizo8RooflineShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        // 前鼻翼 / 引擎盖前端
        p.move(to: CGPoint(x: w * 0.03, y: h * 0.78))
        // 修长俯冲引擎盖至 A 柱根部（平滑过渡，无生硬折角）
        p.addCurve(
            to: CGPoint(x: w * 0.29, y: h * 0.52),
            control1: CGPoint(x: w * 0.11, y: h * 0.62),
            control2: CGPoint(x: w * 0.20, y: h * 0.55)
        )
        // 大倾角 A 柱流畅衔接溜背穹顶
        p.addCurve(
            to: CGPoint(x: w * 0.57, y: h * 0.16),
            control1: CGPoint(x: w * 0.36, y: h * 0.45),
            control2: CGPoint(x: w * 0.44, y: h * 0.16)
        )
        // Fastback 溜背车顶自然滑向后备箱小鸭尾
        p.addCurve(
            to: CGPoint(x: w * 0.90, y: h * 0.53),
            control1: CGPoint(x: w * 0.72, y: h * 0.16),
            control2: CGPoint(x: w * 0.81, y: h * 0.44)
        )
        // 微微上翘的运动鸭尾收锋
        p.addQuadCurve(
            to: CGPoint(x: w * 0.97, y: h * 0.57),
            control: CGPoint(x: w * 0.945, y: h * 0.51)
        )
        return p
    }
}

private struct Arrizo8ShoulderCreaseShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.15, y: h * 0.84))
        p.addCurve(
            to: CGPoint(x: w * 0.90, y: h * 0.70),
            control1: CGPoint(x: w * 0.42, y: h * 0.76),
            control2: CGPoint(x: w * 0.70, y: h * 0.74)
        )
        return p
    }
}

/// 极光映晖贯穿式迎宾灯带 + 两侧羽翼矩阵灯组（自中心向两侧对称展开）。
private struct Arrizo8AuroraLightBar: View {
    let barProgress: CGFloat
    let wingProgress: CGFloat
    let pulseBoost: CGFloat

    var body: some View {
        ZStack {
            // 广域极光氛围柔晕
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.24, green: 0.54, blue: 1.0).opacity(0.0),
                            Color(red: 0.30, green: 0.62, blue: 1.0).opacity(0.50 + 0.25 * pulseBoost),
                            Color(red: 0.68, green: 0.86, blue: 1.0).opacity(0.75 + 0.20 * pulseBoost),
                            Color(red: 0.30, green: 0.62, blue: 1.0).opacity(0.50 + 0.25 * pulseBoost),
                            Color(red: 0.24, green: 0.54, blue: 1.0).opacity(0.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 8 + 3 * pulseBoost)
                .scaleEffect(x: max(0.001, barProgress), y: 1, anchor: .center)
                .blur(radius: 8)

            // 贯穿式灯带主发光核心（两端略内收，为两侧羽翼矩阵灯组留出精致呼吸间距）
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.38, green: 0.68, blue: 1.0).opacity(0.20),
                            Color(red: 0.78, green: 0.91, blue: 1.0),
                            Color.white,
                            Color(red: 0.78, green: 0.91, blue: 1.0),
                            Color(red: 0.38, green: 0.68, blue: 1.0).opacity(0.20),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 2.0)
                .padding(.horizontal, 34)
                .scaleEffect(x: max(0.001, barProgress), y: 1, anchor: .center)
                .shadow(color: Color(red: 0.45, green: 0.74, blue: 1.0).opacity(0.85), radius: 4)

            // 两侧羽翼式分段 LED 矩阵灯段
            HStack {
                wingCluster(mirror: false)
                Spacer()
                wingCluster(mirror: true)
            }
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func wingCluster(mirror: Bool) -> some View {
        // 3 道递进倾斜羽翼光刃，从内向外依次亮起
        let segments: [(idx: Int, height: CGFloat)] = mirror
            ? [(0, 6), (1, 9), (2, 12)]
            : [(2, 12), (1, 9), (0, 6)]

        HStack(spacing: 5) {
            ForEach(segments, id: \.idx) { seg in
                let threshold = CGFloat(seg.idx) * 0.28
                let local = max(0, min(1, (wingProgress - threshold) / 0.44))
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.95),
                                Color(red: 0.46, green: 0.74, blue: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2.6, height: seg.height)
                    .rotationEffect(.degrees(mirror ? 18 : -18))
                    .opacity(Double(local) * (0.85 + 0.15 * Double(pulseBoost)))
                    .scaleEffect(y: 0.4 + 0.6 * local)
                    .shadow(color: Color(red: 0.38, green: 0.68, blue: 1.0).opacity(0.8 * Double(local)), radius: 4)
            }
        }
    }
}

/// 宽体扁平工业几何体 `ARRIZO 8` 矢量主标（拉丝铂银金属质感 + 醒目镀铬数字 8）。
private struct Arrizo8WideWordmark: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let stroke = h * 0.155
            let top = stroke * 0.50
            let bot = h - stroke * 0.50
            let mid = h * 0.50

            // 裁剪至字框顶底，让斜脚 A 与 R 的底部呈现激光切割般的平齐基线
            ctx.clip(to: Path(CGRect(x: -4, y: 0, width: w + 8, height: h)))

            // 按比例分配各字符宽度，确保宽体舒展且 I 字不产生空洞感
            let units: [CGFloat] = [
                1.12, // A
                1.02, // R
                1.02, // R
                0.24, // I
                0.98, // Z
                1.08, // O
                1.16, // 8
            ]
            let letterGapUnit: CGFloat = 0.26
            let wordGapUnit: CGFloat = 0.74
            let totalUnits = units.reduce(0, +) + letterGapUnit * 5 + wordGapUnit
            let u = w / totalUnits

            var xPositions: [CGFloat] = []
            var cursor: CGFloat = 0
            for (idx, unit) in units.enumerated() {
                xPositions.append(cursor)
                cursor += unit * u
                if idx == 5 {
                    cursor += wordGapUnit * u
                } else if idx < 5 {
                    cursor += letterGapUnit * u
                }
            }

            let silverGrad = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [
                    Color(white: 0.96),
                    Color(white: 0.78),
                    Color(white: 0.92),
                    Color(white: 0.68),
                ]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: w, y: h)
            )

            let eightGrad = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [
                    Color.white,
                    Color(red: 0.80, green: 0.90, blue: 1.0),
                    Color(white: 0.96),
                    Color(red: 0.62, green: 0.78, blue: 0.98),
                ]),
                startPoint: CGPoint(x: xPositions[6], y: 0),
                endPoint: CGPoint(x: xPositions[6] + units[6] * u, y: h)
            )

            let style = StrokeStyle(lineWidth: stroke, lineCap: .butt, lineJoin: .round)

            // 0. A（宽体平顶几何 A，斜脚延伸至裁剪线以下保证平齐基线）
            do {
                let x = xPositions[0]
                let lw = units[0] * u
                let leftFootX = x + stroke * 0.55
                let rightFootX = x + lw - stroke * 0.55
                let leftApexX = x + lw * 0.42
                let rightApexX = x + lw * 0.58
                let overshoot = stroke * 0.45
                let footDx = (leftFootX - leftApexX) / (h - top) * overshoot

                var p = Path()
                p.move(to: CGPoint(x: leftFootX + footDx, y: h + overshoot))
                p.addLine(to: CGPoint(x: leftApexX, y: top))
                p.addLine(to: CGPoint(x: rightApexX, y: top))
                p.addLine(to: CGPoint(x: rightFootX - footDx, y: h + overshoot))

                let barT: CGFloat = 0.68
                let barY = top + (h - top) * barT
                let barLeftX = leftApexX + (leftFootX - leftApexX) * barT
                let barRightX = rightApexX + (rightFootX - rightApexX) * barT
                p.move(to: CGPoint(x: barLeftX, y: barY))
                p.addLine(to: CGPoint(x: barRightX, y: barY))

                ctx.stroke(p, with: silverGrad, style: style)
            }

            // 1 & 2. R（两次，宽体工业圆角 R，与 CHERY 字族统一）
            for idx in [1, 2] {
                let x = xPositions[idx]
                let lw = units[idx] * u
                let lx = x + stroke * 0.50
                let rx = x + lw - stroke * 0.50
                let r = h * 0.24
                let bowlBottom = mid + h * 0.03
                let legStartX = x + lw * 0.56
                let legEndX = x + lw - stroke * 0.45
                let overshoot = stroke * 0.45
                let legDx = (legEndX - legStartX) / (h - bowlBottom) * overshoot

                var p = Path()
                p.move(to: CGPoint(x: lx, y: h))
                p.addLine(to: CGPoint(x: lx, y: top))
                p.addLine(to: CGPoint(x: rx - r * 0.65, y: top))
                p.addQuadCurve(
                    to: CGPoint(x: rx, y: (top + bowlBottom) * 0.50),
                    control: CGPoint(x: rx, y: top)
                )
                p.addQuadCurve(
                    to: CGPoint(x: rx - r * 0.65, y: bowlBottom),
                    control: CGPoint(x: rx, y: bowlBottom)
                )
                p.addLine(to: CGPoint(x: lx, y: bowlBottom))
                p.move(to: CGPoint(x: legStartX, y: bowlBottom))
                p.addLine(to: CGPoint(x: legEndX + legDx, y: h + overshoot))

                ctx.stroke(p, with: silverGrad, style: style)
            }

            // 3. I（利落垂直立柱）
            do {
                let x = xPositions[3]
                let lw = units[3] * u
                let cx = x + lw * 0.50
                var p = Path()
                p.move(to: CGPoint(x: cx, y: 0))
                p.addLine(to: CGPoint(x: cx, y: h))
                ctx.stroke(p, with: silverGrad, style: style)
            }

            // 4. Z（锋锐几何对角 Z）
            do {
                let x = xPositions[4]
                let lw = units[4] * u
                var p = Path()
                p.move(to: CGPoint(x: x, y: top))
                p.addLine(to: CGPoint(x: x + lw - stroke * 0.25, y: top))
                p.addLine(to: CGPoint(x: x + stroke * 0.25, y: bot))
                p.addLine(to: CGPoint(x: x + lw, y: bot))
                ctx.stroke(p, with: silverGrad, style: style)
            }

            // 5. O（宽体超椭圆几何 O）
            do {
                let x = xPositions[5]
                let lw = units[5] * u
                let rect = CGRect(
                    x: x + stroke * 0.55,
                    y: top,
                    width: lw - stroke * 1.1,
                    height: bot - top
                )
                let corner = (bot - top) * 0.34
                let p = Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
                ctx.stroke(p, with: silverGrad, style: style)
            }

            // 6. 8（雕塑感宽体双环几何 8：上下环在腰线处共线无缝衔接，确保笔画等宽利落）
            do {
                let x = xPositions[6]
                let lw = units[6] * u
                let waistY = h * 0.47
                let upperInset = lw * 0.04

                let upperRect = CGRect(
                    x: x + stroke * 0.50 + upperInset,
                    y: top,
                    width: lw - stroke - upperInset * 2,
                    height: waistY - top
                )
                let lowerRect = CGRect(
                    x: x + stroke * 0.50,
                    y: waistY,
                    width: lw - stroke,
                    height: bot - waistY
                )

                var p = Path()
                p.addRoundedRect(
                    in: upperRect,
                    cornerSize: CGSize(width: upperRect.height * 0.45, height: upperRect.height * 0.45),
                    style: .continuous
                )
                p.addRoundedRect(
                    in: lowerRect,
                    cornerSize: CGSize(width: lowerRect.height * 0.46, height: lowerRect.height * 0.46),
                    style: .continuous
                )

                let eightStyle = StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round)
                ctx.stroke(p, with: eightGrad, style: eightStyle)
            }
        }
        .shadow(color: Color(red: 0.25, green: 0.52, blue: 1.0).opacity(0.28), radius: 12, y: 2)
        .shadow(color: Color.black.opacity(0.55), radius: 6, y: 4)
    }
}

// MARK: - CHERY 奇瑞品牌经典开场动画

/// 电影级动态奇瑞品牌开场动画：
/// 1. 暗场中心展厅聚光灯缓缓亮起
/// 2. 经典奇瑞封闭宽椭圆外环 + 中央锐利「人」字双翼流光描边并转为拉丝金属质感
/// 3. 扁宽几何 CHERY 字母标逐字上浮显现，随后一道 45° 镜面金属扫光掠过全局
/// 4. 微微推近淡出，无缝衔接动态光场爱车驾驶舱
private struct CheryBrandSplashContent: View {
    let allowHoldFlag: Bool
    let onFinish: () -> Void

    @State private var bgGlow: CGFloat = 0
    @State private var ringProgress: CGFloat = 0
    @State private var wingProgress: CGFloat = 0
    @State private var solidFillOpacity: Double = 0
    @State private var logoScale: CGFloat = 0.90
    @State private var wordmarkProgress: Double = 0
    @State private var sheenOffset: CGFloat = -1.3
    @State private var exiting = false

    var body: some View {
        ZStack {
            // 深炭灰径向聚光展厅背景（参考原图质感：中心暖灰柔光，四周渐暗深黑）
            Color(red: 0.085, green: 0.085, blue: 0.090)
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    Color(red: 0.36, green: 0.35, blue: 0.34).opacity(0.88 * bgGlow),
                    Color(red: 0.21, green: 0.21, blue: 0.22).opacity(0.65 * bgGlow),
                    Color(red: 0.09, green: 0.09, blue: 0.10).opacity(0.0),
                ],
                center: .center,
                startRadius: 12,
                endRadius: 310
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                Spacer()

                VStack(spacing: 18) {
                    // 1. 奇瑞经典宽椭圆 + 人字双翼动态矢量徽标
                    ZStack {
                        // 流光描边层（入场时勾勒轮廓）
                        CheryOvalShape()
                            .trim(from: 0, to: ringProgress)
                            .stroke(
                                metallicGradient,
                                style: StrokeStyle(lineWidth: 6.5, lineCap: .round, lineJoin: .round)
                            )

                        CheryCenterWingShape()
                            .trim(from: 0, to: wingProgress)
                            .stroke(
                                metallicGradient,
                                style: StrokeStyle(lineWidth: 6.5, lineCap: .round, lineJoin: .miter)
                            )

                        // 实心饱满拉丝金属层（带真实透视粗细变化，完全还原奇瑞原标神韵）
                        CheryAuthenticEmblem()
                            .opacity(solidFillOpacity)
                    }
                    .frame(width: 164, height: 68)
                    .scaleEffect(logoScale)

                    // 2. 宽体扁平几何 CHERY 字母标
                    CheryWideWordmark(reveal: wordmarkProgress)
                        .frame(width: 248, height: 30)
                        .opacity(wordmarkProgress)
                        .offset(y: (1 - wordmarkProgress) * 10)
                }
                // 45° 镜面金属扫光层
                .overlay {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.55), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 72)
                        .rotationEffect(.degrees(22))
                        .offset(x: sheenOffset * geo.size.width)
                    }
                    .mask {
                        VStack(spacing: 18) {
                            CheryAuthenticEmblem().frame(width: 164, height: 68)
                            CheryWideWordmark(reveal: 1).frame(width: 248, height: 30)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .scaleEffect(exiting ? 1.06 : 1.0)
                .opacity(exiting ? 0 : 1)

                Spacer()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finishNow() }
        .task { await runChoreography() }
    }

    private var metallicGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(white: 0.90),
                Color(white: 0.72),
                Color(white: 0.86),
                Color(white: 0.64),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func runChoreography() async {
        // 阶段 1：展厅聚光渐亮 + 椭圆外环顺滑描边
        withAnimation(.easeOut(duration: 0.55)) {
            bgGlow = 1.0
        }
        withAnimation(.easeInOut(duration: 0.52)) {
            ringProgress = 1.0
        }
        try? await Task.sleep(for: .milliseconds(240))

        // 阶段 2：中央人字双翼向上汇聚
        withAnimation(.easeOut(duration: 0.44)) {
            wingProgress = 1.0
        }
        try? await Task.sleep(for: .milliseconds(260))

        // 阶段 3：化为立体金属实体 + 微微回弹定格
        withAnimation(.spring(response: 0.50, dampingFraction: 0.80)) {
            solidFillOpacity = 1.0
            logoScale = 1.0
        }
        try? await Task.sleep(for: .milliseconds(160))

        // 阶段 4：CHERY 宽体字标上浮浮现 + 镜面扫光掠过
        withAnimation(.easeOut(duration: 0.42)) {
            wordmarkProgress = 1.0
        }
        try? await Task.sleep(for: .milliseconds(180))
        withAnimation(.easeInOut(duration: 0.68)) {
            sheenOffset = 1.6
        }

        if allowHoldFlag, CommandLine.arguments.contains("-splash") { return }

        try? await Task.sleep(for: .milliseconds(760))
        finishNow()
    }

    private func finishNow() {
        guard !exiting else { return }
        withAnimation(.easeIn(duration: 0.28)) {
            exiting = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            onFinish()
        }
    }
}

// MARK: - 奇瑞标准宽椭圆 + 双翼人字矢量图形

private struct CheryOvalShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ellipseIn: rect.insetBy(dx: rect.width * 0.04, dy: rect.height * 0.08))
    }
}

private struct CheryCenterWingShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let cx = rect.midX
        let bottomY = rect.height * 0.86
        let topY = rect.height * 0.12
        let spread = rect.width * 0.255
        p.move(to: CGPoint(x: cx - spread, y: bottomY))
        p.addQuadCurve(
            to: CGPoint(x: cx, y: topY),
            control: CGPoint(x: cx - spread * 0.42, y: rect.height * 0.42)
        )
        p.addQuadCurve(
            to: CGPoint(x: cx + spread, y: bottomY),
            control: CGPoint(x: cx + spread * 0.42, y: rect.height * 0.42)
        )
        return p
    }
}

/// 还原奇瑞真标的立体粗细过渡：外环左右侧较厚、顶部略收窄，中央双翼自然融合进上下环缘。
private struct CheryAuthenticEmblem: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let cx = w * 0.5
            let cy = h * 0.5

            let silverGrad = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [
                    Color(white: 0.88),
                    Color(white: 0.72),
                    Color(white: 0.84),
                    Color(white: 0.68),
                ]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: w, y: h)
            )

            // 1. 外椭圆（通过内外椭圆偶奇填充制造真实的顶部稍细、左右及底部饱满的金属环）
            var ring = Path()
            ring.addEllipse(in: CGRect(x: w * 0.02, y: h * 0.05, width: w * 0.96, height: h * 0.90))
            ring.addEllipse(in: CGRect(x: w * 0.12, y: h * 0.17, width: w * 0.76, height: h * 0.62))
            ctx.fill(ring, with: silverGrad, style: FillStyle(eoFill: true))

            // 2. 中央无横杠「人」字双臂（饱满楔形融合至上下椭圆环）
            var leftArm = Path()
            leftArm.move(to: CGPoint(x: cx - w * 0.285, y: h * 0.84))
            leftArm.addQuadCurve(
                to: CGPoint(x: cx - w * 0.032, y: h * 0.07),
                control: CGPoint(x: cx - w * 0.16, y: h * 0.44)
            )
            leftArm.addLine(to: CGPoint(x: cx + w * 0.028, y: h * 0.15))
            leftArm.addQuadCurve(
                to: CGPoint(x: cx - w * 0.178, y: h * 0.88),
                control: CGPoint(x: cx - w * 0.095, y: h * 0.52)
            )
            leftArm.closeSubpath()
            ctx.fill(leftArm, with: silverGrad)

            var rightArm = Path()
            rightArm.move(to: CGPoint(x: cx + w * 0.285, y: h * 0.84))
            rightArm.addQuadCurve(
                to: CGPoint(x: cx + w * 0.032, y: h * 0.07),
                control: CGPoint(x: cx + w * 0.16, y: h * 0.44)
            )
            rightArm.addLine(to: CGPoint(x: cx - w * 0.028, y: h * 0.15))
            rightArm.addQuadCurve(
                to: CGPoint(x: cx + w * 0.178, y: h * 0.88),
                control: CGPoint(x: cx + w * 0.095, y: h * 0.52)
            )
            rightArm.closeSubpath()
            ctx.fill(rightArm, with: silverGrad)

            // 顶部极细柔和光泽高亮
            var topHighlight = Path()
            topHighlight.move(to: CGPoint(x: cx - w * 0.24, y: h * 0.12))
            topHighlight.addQuadCurve(
                to: CGPoint(x: cx + w * 0.24, y: h * 0.12),
                control: CGPoint(x: cx, y: h * 0.04)
            )
            ctx.stroke(
                topHighlight,
                with: .color(.white.opacity(0.22)),
                style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
            )
            _ = cy
        }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }
}

/// 扁宽工业几何体 `CHERY` 矢量字标（高度还原奇瑞品牌拉宽无衬线字体特征）。
private struct CheryWideWordmark: View {
    let reveal: Double

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let stroke = h * 0.185
            let gap = w * 0.042
            let letterW = (w - gap * 4) / 5
            let radius = h * 0.28

            let grad = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color(white: 0.86), Color(white: 0.72), Color(white: 0.82)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: w, y: h)
            )
            let style = StrokeStyle(lineWidth: stroke, lineCap: .butt, lineJoin: .round)

            let top = stroke * 0.55
            let bot = h - stroke * 0.55
            let mid = h * 0.50

            func origin(_ i: Int) -> CGFloat { CGFloat(i) * (letterW + gap) }

            // C
            do {
                let x = origin(0)
                var p = Path()
                p.move(to: CGPoint(x: x + letterW, y: top))
                p.addLine(to: CGPoint(x: x + radius, y: top))
                p.addQuadCurve(to: CGPoint(x: x + stroke * 0.5, y: mid), control: CGPoint(x: x + stroke * 0.5, y: top))
                p.addQuadCurve(to: CGPoint(x: x + radius, y: bot), control: CGPoint(x: x + stroke * 0.5, y: bot))
                p.addLine(to: CGPoint(x: x + letterW, y: bot))
                ctx.stroke(p, with: grad, style: style)
            }

            // H
            do {
                let x = origin(1)
                let lx = x + stroke * 0.55
                let rx = x + letterW - stroke * 0.55
                var p = Path()
                p.move(to: CGPoint(x: lx, y: 0))
                p.addLine(to: CGPoint(x: lx, y: h))
                p.move(to: CGPoint(x: rx, y: 0))
                p.addLine(to: CGPoint(x: rx, y: h))
                p.move(to: CGPoint(x: lx, y: mid))
                p.addLine(to: CGPoint(x: rx, y: mid))
                ctx.stroke(p, with: grad, style: style)
            }

            // E
            do {
                let x = origin(2)
                let lx = x + stroke * 0.55
                var p = Path()
                p.move(to: CGPoint(x: x + letterW, y: top))
                p.addLine(to: CGPoint(x: lx, y: top))
                p.addLine(to: CGPoint(x: lx, y: bot))
                p.addLine(to: CGPoint(x: x + letterW, y: bot))
                p.move(to: CGPoint(x: lx, y: mid))
                p.addLine(to: CGPoint(x: x + letterW * 0.88, y: mid))
                ctx.stroke(p, with: grad, style: style)
            }

            // R
            do {
                let x = origin(3)
                let lx = x + stroke * 0.55
                let rx = x + letterW - stroke * 0.55
                var p = Path()
                p.move(to: CGPoint(x: lx, y: h))
                p.addLine(to: CGPoint(x: lx, y: top))
                p.addLine(to: CGPoint(x: rx - radius * 0.6, y: top))
                p.addQuadCurve(to: CGPoint(x: rx, y: (top + mid) * 0.52), control: CGPoint(x: rx, y: top))
                p.addQuadCurve(to: CGPoint(x: rx - radius * 0.6, y: mid + h * 0.04), control: CGPoint(x: rx, y: mid + h * 0.04))
                p.addLine(to: CGPoint(x: lx, y: mid + h * 0.04))
                p.move(to: CGPoint(x: x + letterW * 0.58, y: mid + h * 0.04))
                p.addLine(to: CGPoint(x: x + letterW * 0.96, y: h))
                ctx.stroke(p, with: grad, style: style)
            }

            // Y
            do {
                let x = origin(4)
                let cx = x + letterW * 0.50
                var p = Path()
                p.move(to: CGPoint(x: x + stroke * 0.3, y: 0))
                p.addLine(to: CGPoint(x: cx, y: mid + h * 0.04))
                p.addLine(to: CGPoint(x: x + letterW - stroke * 0.3, y: 0))
                p.move(to: CGPoint(x: cx, y: mid + h * 0.02))
                p.addLine(to: CGPoint(x: cx, y: h))
                ctx.stroke(p, with: grad, style: style)
            }
            _ = reveal
        }
    }
}
