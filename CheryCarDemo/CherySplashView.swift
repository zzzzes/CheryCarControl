import SwiftUI

/// 电影级动态奇瑞品牌开场动画：
/// 1. 暗场中心展厅聚光灯缓缓亮起
/// 2. 经典奇瑞封闭宽椭圆外环 + 中央锐利「人」字双翼流光描边并转为拉丝金属质感
/// 3. 扁宽几何 CHERY 字母标逐字上浮显现，随后一道 45° 镜面金属扫光掠过全局
/// 4. 微微推近淡出，无缝衔接动态光场爱车驾驶舱
struct CherySplashView: View {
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

        if CommandLine.arguments.contains("-splash") { return }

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
