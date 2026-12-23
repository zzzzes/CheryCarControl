import SwiftUI
import CheryVehicleSDK
import SceneKit
import UIKit

/// 3D 交互展车台：支持 360° 水平 + 俯仰全方向无死角轨道查看、双指缩放与双击复位。
/// 优先加载 `customModelURL`（用户导入的 `.usdz`）；艾瑞泽 8 其次加载 bundle 内
/// `arrizo8.usdz`（2024 款 1.6T 智版外观，钻石银 + 黑色内饰），其他车型加载 `car.usdz`，
/// 否则使用参数化光滑放样曲面车模（支持「现代 SUV / 溜背轿跑」双造型与 5 种车漆）。
struct CarSceneView: UIViewRepresentable {
    var customModelURL: URL? = nil
    var vehicleName: String = ""
    var bodyStyle: CarBodyStyle = .suv
    var paintFinish: CarPaintFinish = .glacierSilver
    let locked: Bool?
    let engineOn: Bool?
    let acOn: Bool?
    let isDark: Bool
    var resetTrigger: Int = 0
    /// 初始相机距离；保证 360° 任意角度（包括正侧面横放）完整落于屏幕内不裁切。
    var defaultDistance: Float = 7.3
    /// 开屏动画退场后触发车辆驶入中央动画。
    var stageReady: Bool = true
    /// 四轮胎压（左前/右前/左后/右后），以带引线 3D 悬浮胶囊标在车轮外侧。
    var tyres: [JSON] = []
    var showTyreBadges: Bool = true

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: CGRect(x: 0, y: 0, width: 360, height: 240))
        let scene = Self.buildScene(
            customModelURL: customModelURL,
            vehicleName: vehicleName,
            bodyStyle: bodyStyle,
            paintFinish: paintFinish,
            isDark: isDark
        )
        view.scene = scene
        view.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.allowsCameraControl = false
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = false
        view.isPlaying = true
        view.autoenablesDefaultLighting = false

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        view.addGestureRecognizer(pinch)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)

        context.coordinator.view = view
        context.coordinator.lastResetTrigger = resetTrigger
        context.coordinator.lastIsDark = isDark
        context.coordinator.lastModelURL = customModelURL
        context.coordinator.lastResolvedModelURL = customModelURL ?? Self.builtInModelURL(for: vehicleName)
        context.coordinator.lastBodyStyle = bodyStyle
        context.coordinator.lastPaintFinish = paintFinish
        context.coordinator.lastShowTyreBadges = showTyreBadges
        context.coordinator.applyOrbit(animated: false)

        Self.applyDynamicState(to: scene, locked: locked, engineOn: engineOn, acOn: acOn, isDark: isDark)
        Self.updateWheelBadges(in: scene, tyres: tyres, visible: showTyreBadges, isDark: isDark)
        context.coordinator.lastTyreSignature = Self.tyreSignature(tyres)
        context.coordinator.lastBadgeIsDark = isDark
        context.coordinator.updateBadgeDepthOpacity()
        context.coordinator.didPlayArrival = true
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        var sceneRebuilt = false
        let resolvedURL = customModelURL ?? Self.builtInModelURL(for: vehicleName)
        let needsRebuild = context.coordinator.lastResolvedModelURL != resolvedURL
            || (resolvedURL == nil && context.coordinator.lastBodyStyle != bodyStyle)

        if needsRebuild {
            context.coordinator.lastModelURL = customModelURL
            context.coordinator.lastResolvedModelURL = resolvedURL
            context.coordinator.lastBodyStyle = bodyStyle
            context.coordinator.lastPaintFinish = paintFinish
            let scene = Self.buildScene(
                customModelURL: customModelURL,
                vehicleName: vehicleName,
                bodyStyle: bodyStyle,
                paintFinish: paintFinish,
                isDark: isDark
            )
            view.scene = scene
            view.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
            context.coordinator.resetOrbit(animated: false)
            sceneRebuilt = true
        }
        guard let scene = view.scene else { return }
        if view.pointOfView == nil {
            view.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
        }
        if context.coordinator.lastIsDark != isDark || context.coordinator.lastPaintFinish != paintFinish {
            context.coordinator.lastIsDark = isDark
            context.coordinator.lastPaintFinish = paintFinish
            Self.updatePalette(in: scene, paintFinish: paintFinish, isDark: isDark)
        }
        if context.coordinator.lastResetTrigger != resetTrigger {
            context.coordinator.lastResetTrigger = resetTrigger
            context.coordinator.resetOrbit(animated: true)
        }
        let signature = Self.tyreSignature(tyres)
        let tyreModeChanged = context.coordinator.lastShowTyreBadges != showTyreBadges
        if sceneRebuilt
            || context.coordinator.lastTyreSignature != signature
            || context.coordinator.lastBadgeIsDark != isDark
            || tyreModeChanged {
            context.coordinator.lastTyreSignature = signature
            context.coordinator.lastBadgeIsDark = isDark
            context.coordinator.lastShowTyreBadges = showTyreBadges
            Self.updateWheelBadges(in: scene, tyres: tyres, visible: showTyreBadges, isDark: isDark)
            if tyreModeChanged {
                if showTyreBadges {
                    context.coordinator.enterOverheadTyreView()
                } else {
                    context.coordinator.resetOrbit(animated: true)
                }
            }
            context.coordinator.updateBadgeDepthOpacity()
        }
        Self.applyDynamicState(to: scene, locked: locked, engineOn: engineOn, acOn: acOn, isDark: isDark)
        if stageReady, !context.coordinator.didPlayArrival {
            context.coordinator.didPlayArrival = true
            Self.playDriveInAnimation(in: scene)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(distance: defaultDistance) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var view: SCNView?
        static let defaultYaw: Float = 0.66
        static let defaultPitch: Float = 0.22

        private let preferredDistance: Float
        private var yaw: Float
        private var pitch: Float
        private var distance: Float
        private var lastTranslation = CGPoint.zero
        private var pinchStartDistance: Float

        init(distance: Float) {
            let clamped = max(4, distance)
            preferredDistance = clamped
            self.distance = clamped
            pinchStartDistance = clamped
            yaw = Self.defaultYaw
            pitch = Self.defaultPitch
            super.init()
        }

        var lastResetTrigger = 0
        var didPlayArrival = false
        var lastIsDark = false
        var lastModelURL: URL?
        var lastResolvedModelURL: URL?
        var lastBodyStyle: CarBodyStyle = .suv
        var lastPaintFinish: CarPaintFinish = .glacierSilver
        var lastTyreSignature = ""
        var lastBadgeIsDark = false
        var lastShowTyreBadges = true

        /// 允许水平旋转与外层 ScrollView 纵向滚动智能分离，避免手势打架。
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer, let view else { return true }
            let v = pan.velocity(in: view)
            // 明显纵向快速滑动交给外层 ScrollView，水平或斜向滑动留给 3D 旋转
            return abs(v.x) >= abs(v.y) * 0.55
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view else { return }
            let width = max(view.bounds.width, 1)
            let height = max(view.bounds.height, 1)
            switch gesture.state {
            case .began:
                lastTranslation = .zero
            case .changed:
                let t = gesture.translation(in: view)
                let dx = Float(t.x - lastTranslation.x) / Float(width)
                let dy = Float(t.y - lastTranslation.y) / Float(height)
                lastTranslation = t
                yaw -= dx * 4.6
                pitch = max(0.08, min(1.28, pitch + dy * 2.2))
                applyOrbit(animated: false)
                updateBadgeDepthOpacity()
            case .ended:
                let vx = Float(gesture.velocity(in: view).x) / Float(width)
                let inertia = max(-0.52, min(0.52, -vx * 0.11))
                yaw += inertia
                applyOrbit(animated: true, duration: 0.30)
                updateBadgeDepthOpacity()
            default:
                break
            }
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                pinchStartDistance = distance
            case .changed:
                let scale = max(0.55, min(1.85, Float(gesture.scale)))
                distance = max(preferredDistance * 0.6, min(preferredDistance * 1.6, pinchStartDistance / scale))
                applyOrbit(animated: false)
            default:
                break
            }
        }

        @objc func handleDoubleTap() {
            resetOrbit(animated: true)
        }

        func resetOrbit(animated: Bool) {
            yaw = Self.defaultYaw
            pitch = Self.defaultPitch
            distance = preferredDistance
            applyOrbit(animated: animated, duration: 0.55)
            updateBadgeDepthOpacity()
        }

        func enterOverheadTyreView() {
            yaw = .pi
            pitch = 1.36
            distance = max(preferredDistance * 1.15, 8.2)
            applyOrbit(animated: true, duration: 0.60)
            updateBadgeDepthOpacity()
        }

        func applyOrbit(animated: Bool, duration: CFTimeInterval = 0.35) {
            guard let camera = view?.scene?.rootNode.childNode(withName: "camera", recursively: true) else { return }
            let target = SCNVector3(0, 0.68, 0)
            let horiz = distance * cos(pitch)
            let pos = SCNVector3(
                horiz * sin(yaw),
                target.y + distance * sin(pitch),
                horiz * cos(yaw)
            )
            if animated {
                SCNTransaction.begin()
                SCNTransaction.animationDuration = duration
                SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
                camera.position = pos
                camera.look(at: target)
                SCNTransaction.commit()
            } else {
                camera.position = pos
                camera.look(at: target)
            }
        }

        /// 根据相机朝向动态调整四个胎压标签的层次透明度：
        /// 近侧车轮清晰全亮，背向远侧的非告警车轮轻度淡化且略缩，避免压在挡风玻璃上喧宾夺主；
        /// 告警轮胎（如低压）始终保持醒目高亮。
        func updateBadgeDepthOpacity() {
            guard let scene = view?.scene else { return }
            let camDirX = sin(yaw)
            let camDirZ = cos(yaw)
            let wheelDirs: [(Float, Float)] = [
                (-0.7, 0.7), (0.7, 0.7), (-0.7, -0.7), (0.7, -0.7)
            ]
            for idx in 0..<4 {
                guard let group = scene.rootNode.childNode(withName: "tyreBadgeGroup_\(idx)", recursively: true) else { continue }
                let isWarning = (group.value(forKey: "isWarning") as? Bool) ?? false
                let dot = wheelDirs[idx].0 * camDirX + wheelDirs[idx].1 * camDirZ
                if isWarning {
                    group.opacity = 1.0
                } else {
                    // 俯视角度较高时四轮全部清晰；3/4 侧视时背向轮轻度降权
                    let topBias = max(0, (pitch - 0.55) / 0.55)
                    let base: CGFloat = dot >= -0.15 ? 0.96 : 0.62
                    group.opacity = min(1.0, base + CGFloat(topBias) * 0.34)
                }
            }
        }
    }

    // MARK: - 四轮胎压标签（外扩引线胶囊，不遮挡车身与挡风玻璃）

    private static let wheelNodeNames = ["wheel_FL", "wheel_FR", "wheel_RL", "wheel_RR"]
    private static let wheelPositionLabels = ["左前", "右前", "左后", "右后"]

    private static func tyreSignature(_ tyres: [JSON]) -> String {
        tyres.map {
            "\($0["pressure_kpa"].text)|\($0["temperature_c"].text)|\($0["status"].text)|\($0["warning"].text)"
        }.joined(separator: ";")
    }

    private static func updateWheelBadges(
        in scene: SCNScene,
        tyres: [JSON],
        visible: Bool,
        isDark: Bool
    ) {
        let root = scene.rootNode
        let wheelPositions = wheelWorldPositions(in: scene)
        // 俯视模式下四枚卡片对称排在四轮纯外侧（无任何穿车斜线）
        let offsets: [SCNVector3] = [
            SCNVector3(-1.35, 0.35, 0.0),
            SCNVector3(1.35, 0.35, 0.0),
            SCNVector3(-1.35, 0.35, 0.0),
            SCNVector3(1.35, 0.35, 0.0),
        ]

        for index in 0..<4 {
            let groupName = "tyreBadgeGroup_\(index)"
            root.childNode(withName: groupName, recursively: true)?.removeFromParentNode()

            guard visible, index < tyres.count, tyres[index].object != nil else { continue }
            let info = badgeInfo(tyres[index])
            let hub = wheelPositions[index]
            let badgePos = SCNVector3(
                hub.x + offsets[index].x,
                hub.y + offsets[index].y,
                hub.z + offsets[index].z
            )

            let group = SCNNode()
            group.name = groupName
            group.setValue(info.warning, forKey: "isWarning")

            // 紧凑型磨砂胶囊面板
            let plane = SCNPlane(width: 0.92, height: 0.42)
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.isDoubleSided = true
            mat.writesToDepthBuffer = false
            mat.readsFromDepthBuffer = false
            mat.diffuse.contents = badgeImage(
                position: wheelPositionLabels[index],
                pressure: info.pressure,
                temperature: info.temperature,
                warning: info.warning,
                isDark: isDark
            )
            plane.materials = [mat]

            let pillNode = SCNNode(geometry: plane)
            pillNode.position = badgePos
            pillNode.renderingOrder = 600
            pillNode.castsShadow = false
            pillNode.constraints = [SCNBillboardConstraint()]
            group.addChildNode(pillNode)

            root.addChildNode(group)
        }
    }

    private static func buildLeaderLine(from a: SCNVector3, to b: SCNVector3, color: UIColor) -> SCNNode {
        let dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z
        let length = sqrt(dx * dx + dy * dy + dz * dz)
        guard length > 0.01 else { return SCNNode() }
        let cyl = SCNCylinder(radius: 0.0085, height: CGFloat(length))
        cyl.radialSegmentCount = 8
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = color
        mat.writesToDepthBuffer = false
        cyl.materials = [mat]
        let node = SCNNode(geometry: cyl)
        node.position = SCNVector3((a.x + b.x) * 0.5, (a.y + b.y) * 0.5, (a.z + b.z) * 0.5)
        let dir = simd_normalize(SIMD3<Float>(dx, dy, dz))
        let up = SIMD3<Float>(0, 1, 0)
        node.simdOrientation = simd_quatf(from: up, to: dir)
        node.castsShadow = false
        return node
    }

    private static func badgeInfo(_ entry: JSON) -> (pressure: String, temperature: String?, warning: Bool) {
        func number(_ value: JSON) -> Double? {
            if case .number(let n) = value, n.isFinite { return n }
            return nil
        }
        let pressure = number(entry["pressure_kpa"]).map { String(format: "%.1f", $0 / 100) } ?? "—"
        let temperature = number(entry["temperature_c"]).map { String(format: "%.0f°", $0) }
        var warning = entry["status"].text == "warning"
        if case .bool(let flag) = entry["warning"] { warning = warning || flag }
        return (pressure, temperature, warning)
    }

    private static func wheelWorldPositions(in scene: SCNScene) -> [SCNVector3] {
        let root = scene.rootNode
        let wheels = wheelNodeNames.map { root.childNode(withName: $0, recursively: true) }
        if wheels.allSatisfy({ $0 != nil }) {
            return wheels.map { node in
                let p = node?.simdWorldPosition ?? SIMD3<Float>(0, 0.36, 0)
                return SCNVector3(p.x, p.y, p.z)
            }
        }
        return [
            SCNVector3(-0.92, 0.36, 1.34),
            SCNVector3(0.92, 0.36, 1.34),
            SCNVector3(-0.92, 0.36, -1.34),
            SCNVector3(0.92, 0.36, -1.34),
        ]
    }

    private static func badgeImage(
        position: String,
        pressure: String,
        temperature: String?,
        warning: Bool,
        isDark: Bool
    ) -> UIImage {
        let size = CGSize(width: 152, height: 70)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 16)
            let fill = warning
                ? (isDark
                    ? UIColor(red: 0.24, green: 0.08, blue: 0.09, alpha: 0.94)
                    : UIColor(red: 1.0, green: 0.94, blue: 0.94, alpha: 0.96))
                : (isDark
                    ? UIColor(red: 0.08, green: 0.11, blue: 0.17, alpha: 0.88)
                    : UIColor(white: 1.0, alpha: 0.92))
            fill.setFill()
            path.fill()

            let border = warning
                ? UIColor(red: 0.96, green: 0.28, blue: 0.26, alpha: 0.95)
                : (isDark ? UIColor(white: 1, alpha: 0.18) : UIColor(red: 0.16, green: 0.32, blue: 0.84, alpha: 0.28))
            border.setStroke()
            path.lineWidth = warning ? 2.5 : 1.6
            path.stroke()

            let primary = warning
                ? UIColor(red: 0.96, green: 0.26, blue: 0.24, alpha: 1)
                : (isDark ? UIColor.white : UIColor(white: 0.10, alpha: 1))
            let secondary = isDark ? UIColor(white: 1, alpha: 0.62) : UIColor(white: 0.12, alpha: 0.54)

            (position as NSString).draw(
                at: CGPoint(x: 14, y: 9),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
                    .foregroundColor: secondary,
                ]
            )
            if let temperature {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 13.5, weight: .medium),
                    .foregroundColor: secondary,
                ]
                let t = temperature as NSString
                let ts = t.size(withAttributes: attrs)
                t.draw(at: CGPoint(x: size.width - 14 - ts.width, y: 9), withAttributes: attrs)
            }

            let valStr = NSMutableAttributedString(
                string: pressure,
                attributes: [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 27, weight: .bold),
                    .foregroundColor: primary,
                ]
            )
            valStr.append(NSAttributedString(
                string: " bar",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
                    .foregroundColor: secondary,
                ]
            ))
            let vs = valStr.size()
            valStr.draw(at: CGPoint(x: (size.width - vs.width) / 2, y: 29))
        }
    }

    // MARK: - 动态车况联动

    private static func applyDynamicState(to scene: SCNScene, locked: Bool?, engineOn: Bool?, acOn: Bool?, isDark: Bool) {
        let root = scene.rootNode

        let drlBoost: CGFloat = (engineOn == true) ? 2.5 : (locked == false ? 1.7 : 0.85)
        for name in ["frontDRL", "headlampL", "headlampR"] {
            if let mat = root.childNode(withName: name, recursively: true)?.geometry?.firstMaterial {
                mat.emission.intensity = drlBoost
            }
        }
        if let mat = root.childNode(withName: "tailBar", recursively: true)?.geometry?.firstMaterial {
            mat.emission.intensity = engineOn == true ? 2.0 : (locked == false ? 1.35 : 0.85)
        }
        // 艾瑞泽 8 USDZ 的真实车灯部件：解锁/启动时点亮前大灯与贯穿尾灯。
        for node in root.childNodes(passingTest: { node, _ in
            guard let name = node.name else { return false }
            return name.hasPrefix("qiandadeng_headlight_") || name.hasPrefix("weideng_")
        }) {
            for mat in node.geometry?.materials ?? [] {
                guard let name = mat.name else { continue }
                if node.name?.hasPrefix("qiandadeng_headlight_") == true,
                   name == "light_glass" || name == "Texture_Map" {
                    mat.emission.contents = UIColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 1)
                    mat.emission.intensity = drlBoost * (name == "light_glass" ? 0.62 : 0.24)
                } else if node.name?.hasPrefix("weideng_") == true, name == "RED_Plas" {
                    mat.emission.contents = UIColor(red: 1.0, green: 0.10, blue: 0.06, alpha: 1)
                    mat.emission.intensity = engineOn == true ? 1.65 : (locked == false ? 1.15 : 0.62)
                }
            }
        }
        if let cabinLight = root.childNode(withName: "cabinLight", recursively: true)?.light {
            cabinLight.intensity = acOn == true ? 620 : 0
            cabinLight.color = acOn == true
                ? UIColor(red: 0.26, green: 0.72, blue: 1.0, alpha: 1)
                : UIColor.clear
        }
        if let glassNode = root.childNode(withName: "cabinGlass", recursively: true) {
            glassNode.opacity = acOn == true ? 0.88 : 0.98
        }
        if let ringMat = root.childNode(withName: "stageRing", recursively: true)?.geometry?.firstMaterial {
            let color: UIColor
            if engineOn == true {
                color = UIColor(red: 0.98, green: 0.58, blue: 0.16, alpha: isDark ? 0.44 : 0.28)
            } else if acOn == true {
                color = UIColor(red: 0.24, green: 0.66, blue: 1.0, alpha: isDark ? 0.46 : 0.30)
            } else if locked == false {
                color = UIColor(red: 0.96, green: 0.52, blue: 0.16, alpha: isDark ? 0.34 : 0.22)
            } else {
                color = isDark
                    ? UIColor(red: 0.36, green: 0.56, blue: 1.0, alpha: 0.22)
                    : UIColor(red: 0.14, green: 0.32, blue: 0.86, alpha: 0.14)
            }
            ringMat.diffuse.contents = color
            ringMat.emission.contents = color
        }
    }

    private static func updatePalette(in scene: SCNScene, paintFinish: CarPaintFinish, isDark: Bool) {
        scene.lightingEnvironment.intensity = isDark ? 1.25 : 1.15
        let color = paintFinish.uiColor(isDark: isDark)
        // 程序化车模用 `paintPart` 标记车漆；真实 USDZ 车模（艾瑞泽 8）使用 `CarPaint` 材质。
        for node in scene.rootNode.childNodes(passingTest: { node, _ in
            node.name == "paintPart"
                || (node.geometry?.materials.contains(where: { $0.name == "CarPaint" }) ?? false)
        }) {
            for mat in node.geometry?.materials ?? [] where node.name == "paintPart" || mat.name == "CarPaint" {
                mat.diffuse.contents = color
                mat.metalness.contents = paintFinish.metalness
                mat.roughness.contents = paintFinish.roughness
            }
        }
        if let shadowDisc = scene.rootNode.childNode(withName: "contactShadow", recursively: true) {
            shadowDisc.opacity = isDark ? 0.74 : 0.44
        }
    }

    // MARK: - 3D 车辆驶入中央入场动画（SceneKit 回退车型同样支持）

    private static func stageCarOffscreenForArrival(in scene: SCNScene) {
        guard let car = scene.rootNode.childNode(withName: "car", recursively: false) else { return }
        if car.value(forKey: "parkedZ") == nil {
            car.setValue(NSNumber(value: car.position.z), forKey: "parkedZ")
        }
        let parkedZ = (car.value(forKey: "parkedZ") as? NSNumber)?.floatValue ?? car.position.z
        car.position.z = parkedZ - 4.6
        car.opacity = 0
    }

    private static func playDriveInAnimation(in scene: SCNScene) {
        guard let car = scene.rootNode.childNode(withName: "car", recursively: false) else { return }
        let parkedZ = (car.value(forKey: "parkedZ") as? NSNumber)?.floatValue ?? car.position.z
        car.setValue(NSNumber(value: parkedZ), forKey: "parkedZ")
        car.position.z = parkedZ - 4.6
        car.opacity = 0

        let drive = SCNAction.move(to: SCNVector3(car.position.x, car.position.y, parkedZ), duration: 1.18)
        drive.timingFunction = { t in
            let inv = 1 - t
            return 1 - inv * inv * inv * inv
        }
        let fadeIn = SCNAction.fadeIn(duration: 0.22)
        car.runAction(.group([drive, fadeIn]))

        // 四轮同步顺向滚动（沿 +Z 前进对应绕 +X 正向旋转）
        for name in wheelNodeNames {
            if let wheel = car.childNode(withName: name, recursively: true) {
                let spin = SCNAction.rotateBy(x: CGFloat.pi * 3.4, y: 0, z: 0, duration: 1.18)
                spin.timingFunction = { t in
                    let inv = 1 - t
                    return 1 - inv * inv * inv * inv
                }
                wheel.runAction(spin)
            }
        }
    }

    // MARK: - 场景构造

    /// 艾瑞泽 8 使用随包内置的 2024 款 1.6T 智版 USDZ；其他车型仍回退到可选 `car.usdz`。
    private static func builtInModelURL(for vehicleName: String) -> URL? {
        if VehicleVisualStore.isArrizo8(vehicleName),
           let url = Bundle.main.url(forResource: "arrizo8", withExtension: "usdz") {
            return url
        }
        return Bundle.main.url(forResource: "car", withExtension: "usdz")
    }

    static func buildScene(
        customModelURL: URL? = nil,
        vehicleName: String = "",
        bodyStyle: CarBodyStyle = .suv,
        paintFinish: CarPaintFinish = .glacierSilver,
        isDark: Bool
    ) -> SCNScene {
        if let url = customModelURL ?? builtInModelURL(for: vehicleName),
           let scene = try? SCNScene(url: url, options: [.checkConsistency: true]) {
            // Sketchfab 导出的艾瑞泽 8 在 SceneKit 中已车头朝 +Z，与展台相机/胎压标/接触阴影一致。
            // 只对内置艾瑞泽 8 做真实包围盒居中；用户自带 USDZ 不做额外旋转。
            decorateLoadedScene(scene, isDark: isDark)
            updatePalette(in: scene, paintFinish: paintFinish, isDark: isDark)
            return scene
        }
        return sculptedCarScene(style: bodyStyle, paintFinish: paintFinish, isDark: isDark)
    }

    /// 取节点子树在 `root` 坐标系下的真实轴对齐包围盒。
    /// USDZ 里常有 Sketchfab 根节点的旋转/缩放，`root.boundingBox` 只反映局部坐标，
    /// 直接拿它居中会把车摆偏（艾瑞泽 8 的旋转正好把车长从 Z 轴转到了 X 轴）。
    private static func worldBounds(of root: SCNNode) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
        var minimum = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maximum = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        root.enumerateChildNodes { node, _ in
            guard let geometry = node.geometry else { return }
            let box = geometry.boundingBox
            for x in [box.min.x, box.max.x] {
                for y in [box.min.y, box.max.y] {
                    for z in [box.min.z, box.max.z] {
                        let p = node.convertPosition(SCNVector3(x, y, z), to: root)
                        let v = SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z))
                        minimum = simd_min(minimum, v)
                        maximum = simd_max(maximum, v)
                    }
                }
            }
        }
        return (minimum, maximum)
    }

    private static func decorateLoadedScene(_ scene: SCNScene, isDark: Bool) {
        let root = scene.rootNode
        let car = SCNNode()
        car.name = "car"

        let bounds = worldBounds(of: root)
        let size = bounds.max - bounds.min
        let longest = max(size.x, max(size.y, size.z))
        let scale: Float = longest > 0 ? 4.5 / longest : 1

        for child in root.childNodes {
            child.removeFromParentNode()
            car.addChildNode(child)
        }
        car.scale = SCNVector3(scale, scale, scale)
        car.position = SCNVector3(
            -(bounds.min.x + bounds.max.x) / 2 * scale,
            -bounds.min.y * scale,
            -(bounds.min.z + bounds.max.z) / 2 * scale
        )
        root.addChildNode(car)
        addStudio(to: scene, isDark: isDark)
    }

    // MARK: - 参数化光滑放样曲面 3D 车模（告别方块堆叠）

    private struct BodyProfileSpec {
        let isSedan: Bool
        let length: Float
        let wheelZFront: Float
        let wheelZRear: Float
        let wheelTrackHalf: Float
        let wheelRadius: Float
        let wheelWidth: Float
        let groundClearance: Float
        let bodyBeltY: Float
        let cabinTopY: Float

        static let suv = BodyProfileSpec(
            isSedan: false,
            length: 4.56,
            wheelZFront: 1.38,
            wheelZRear: -1.36,
            wheelTrackHalf: 0.90,
            wheelRadius: 0.385,
            wheelWidth: 0.255,
            groundClearance: 0.23,
            bodyBeltY: 1.00,
            cabinTopY: 1.56
        )

        static let sedan = BodyProfileSpec(
            isSedan: true,
            length: 4.68,
            wheelZFront: 1.42,
            wheelZRear: -1.40,
            wheelTrackHalf: 0.89,
            wheelRadius: 0.355,
            wheelWidth: 0.245,
            groundClearance: 0.16,
            bodyBeltY: 0.89,
            cabinTopY: 1.38
        )
    }

    private struct BodyStation {
        let z: Float
        let halfW: Float
        let bottomY: Float
        let beltY: Float
        let deckY: Float
    }

    private struct CabinStation {
        let z: Float
        let baseHalfW: Float
        let roofHalfW: Float
        let baseY: Float
        let roofY: Float
    }

    private static func sculptedCarScene(
        style: CarBodyStyle,
        paintFinish: CarPaintFinish,
        isDark: Bool
    ) -> SCNScene {
        let spec = (style == .sedan) ? BodyProfileSpec.sedan : BodyProfileSpec.suv
        let scene = SCNScene()
        let root = scene.rootNode

        let paintMat = pbr(
            paintFinish.uiColor(isDark: isDark),
            roughness: paintFinish.roughness,
            metalness: paintFinish.metalness,
            clearCoat: 1.0
        )
        let darkTrimMat = pbr(UIColor(white: 0.09, alpha: 1), roughness: 0.52, metalness: 0.22)
        let glossBlackMat = pbr(UIColor(white: 0.04, alpha: 1), roughness: 0.08, metalness: 0.45, clearCoat: 1.0)
        let satinChromeMat = pbr(UIColor(white: 0.86, alpha: 1), roughness: 0.16, metalness: 0.94)
        let glassMat = pbr(
            UIColor(red: 0.05, green: 0.08, blue: 0.14, alpha: 1),
            roughness: 0.04,
            metalness: 0.88,
            clearCoat: 1.0
        )

        let car = SCNNode()
        car.name = "car"
        root.addChildNode(car)

        // 1. 主车身光滑曲面放样网格（带车头/车尾平面收窄、引擎盖隆起与前后轮拱雕塑感）
        let bodyGeo = buildLoftedBodyGeometry(spec: spec)
        bodyGeo.materials = [paintMat]
        let bodyNode = SCNNode(geometry: bodyGeo)
        bodyNode.name = "paintPart"
        car.addChildNode(bodyNode)

        // 2. 光滑流线内收座舱玻璃（Tumblehome 曲面风挡 + 溜背/SUV 后窗）
        let cabinGeo = buildLoftedCabinGeometry(spec: spec)
        cabinGeo.materials = [glassMat]
        let cabinNode = SCNNode(geometry: cabinGeo)
        cabinNode.name = "cabinGlass"
        car.addChildNode(cabinNode)

        // 3. 悬浮式亮黑全景车顶与双侧车身色 A/C 柱纵梁
        let roofGeo = buildRoofCapGeometry(spec: spec)
        roofGeo.materials = [glossBlackMat]
        car.addChildNode(SCNNode(geometry: roofGeo))

        for side: Float in [-1, 1] {
            let rail = buildRoofArchRail(spec: spec, side: side)
            rail.materials = [paintMat]
            let railNode = SCNNode(geometry: rail)
            railNode.name = "paintPart"
            car.addChildNode(railNode)

            // 侧窗下沿镀铬饰条
            let trim = SCNBox(width: 0.018, height: 0.022, length: CGFloat(spec.isSedan ? 2.48 : 2.52), chamferRadius: 0.008)
            trim.materials = [satinChromeMat]
            let trimNode = SCNNode(geometry: trim)
            trimNode.position = SCNVector3(side * (spec.wheelTrackHalf + 0.03), spec.bodyBeltY - 0.01, -0.22)
            car.addChildNode(trimNode)
        }

        // 4. 运动下裙边、前唇分流器与后扩散器
        let underbody = SCNBox(
            width: CGFloat(spec.wheelTrackHalf * 1.92),
            height: 0.09,
            length: CGFloat(spec.length * 0.88),
            chamferRadius: 0.035
        )
        underbody.materials = [darkTrimMat]
        let underNode = SCNNode(geometry: underbody)
        underNode.position = SCNVector3(0, spec.groundClearance + 0.03, 0)
        car.addChildNode(underNode)

        // 前脸参数化暗影大尺寸格栅 + 银色前唇 + 两侧风道（贴合车头前端面，不被曲面吞没）
        let frontZ = spec.length * 0.5
        let grilleY = spec.groundClearance + (spec.isSedan ? 0.26 : 0.34)
        let grilleH: CGFloat = spec.isSedan ? 0.27 : 0.36
        let grilleFrame = SCNBox(width: 1.12, height: grilleH + 0.03, length: 0.12, chamferRadius: 0.04)
        grilleFrame.materials = [satinChromeMat]
        let frameNode = SCNNode(geometry: grilleFrame)
        frameNode.position = SCNVector3(0, grilleY, frontZ - 0.04)
        car.addChildNode(frameNode)

        let grille = SCNBox(width: 1.06, height: grilleH, length: 0.12, chamferRadius: 0.035)
        grille.materials = [glossBlackMat]
        let grilleNode = SCNNode(geometry: grille)
        grilleNode.position = SCNVector3(0, grilleY, frontZ - 0.025)
        car.addChildNode(grilleNode)

        // 格栅星阵横饰条与中央徽标饰件
        let barCount = spec.isSedan ? 4 : 5
        for i in 0..<barCount {
            let frac = Float(i) / Float(max(1, barCount - 1))
            let y = grilleY - Float(grilleH) * 0.36 + frac * Float(grilleH) * 0.72
            let w: CGFloat = CGFloat(0.86 + frac * 0.16)
            let bar = SCNBox(width: w, height: 0.014, length: 0.03, chamferRadius: 0.006)
            bar.materials = [satinChromeMat]
            let n = SCNNode(geometry: bar)
            n.position = SCNVector3(0, y, frontZ + 0.032)
            car.addChildNode(n)
        }

        // 底部前唇扰流板与双侧导风槽
        let splitter = SCNBox(width: 1.48, height: 0.045, length: 0.18, chamferRadius: 0.02)
        splitter.materials = [darkTrimMat]
        let splitterNode = SCNNode(geometry: splitter)
        splitterNode.position = SCNVector3(0, spec.groundClearance + 0.05, frontZ - 0.07)
        car.addChildNode(splitterNode)

        for side: Float in [-1, 1] {
            let intake = SCNBox(width: 0.18, height: 0.17, length: 0.08, chamferRadius: 0.025)
            intake.materials = [glossBlackMat]
            let inNode = SCNNode(geometry: intake)
            inNode.position = SCNVector3(side * 0.66, grilleY - 0.06, frontZ - 0.12)
            inNode.eulerAngles = SCNVector3(0, side * -0.34, 0)
            car.addChildNode(inNode)
        }

        // 5. 锐利贯穿式 LED 日行灯带 + 贴合式熏黑矩阵大灯
        let drlY = spec.bodyBeltY - (spec.isSedan ? 0.16 : 0.14)
        let drlMat = emissiveMat(
            diffuse: UIColor(white: 0.98, alpha: 1),
            emission: UIColor(red: 0.88, green: 0.96, blue: 1.0, alpha: 1),
            intensity: 1.25
        )
        let drlGeo = buildCurvedLightBlade(halfWidth: 0.78, y: drlY, centerZ: frontZ + 0.01, curveBack: 0.28, height: 0.030)
        drlGeo.materials = [drlMat]
        let drlNode = SCNNode(geometry: drlGeo)
        drlNode.name = "frontDRL"
        car.addChildNode(drlNode)

        for (side, name): (Float, String) in [(-1, "headlampL"), (1, "headlampR")] {
            let housing = SCNBox(width: 0.30, height: 0.068, length: 0.10, chamferRadius: 0.024)
            housing.materials = [glossBlackMat]
            let hNode = SCNNode(geometry: housing)
            hNode.position = SCNVector3(side * 0.59, drlY - 0.048, frontZ - 0.14)
            hNode.eulerAngles = SCNVector3(0, side * -0.34, 0)
            car.addChildNode(hNode)

            let lensMat = emissiveMat(
                diffuse: UIColor(white: 0.98, alpha: 1),
                emission: UIColor(red: 0.90, green: 0.96, blue: 1.0, alpha: 1),
                intensity: 1.35
            )
            let lens = SCNBox(width: 0.22, height: 0.030, length: 0.035, chamferRadius: 0.012)
            lens.materials = [lensMat]
            let lNode = SCNNode(geometry: lens)
            lNode.name = name
            lNode.position = SCNVector3(side * 0.60, drlY - 0.048, frontZ - 0.098)
            lNode.eulerAngles = SCNVector3(0, side * -0.34, 0)
            car.addChildNode(lNode)
        }

        // 6. 熏黑 3D 贯穿尾灯 + 尾翼 + 双边镀铬尾喉
        let rearZ = -spec.length * 0.5 + 0.03
        let tailY = spec.bodyBeltY - (spec.isSedan ? 0.04 : 0.06)
        let tailMat = emissiveMat(
            diffuse: UIColor(red: 0.52, green: 0.04, blue: 0.06, alpha: 1),
            emission: UIColor(red: 1.0, green: 0.14, blue: 0.15, alpha: 1),
            intensity: 1.05
        )
        let tailGeo = buildCurvedLightBlade(halfWidth: 0.83, y: tailY, centerZ: rearZ - 0.015, curveBack: -0.18, height: 0.048)
        tailGeo.materials = [tailMat]
        let tailNode = SCNNode(geometry: tailGeo)
        tailNode.name = "tailBar"
        car.addChildNode(tailNode)

        // 后扩散器与双边镀铬排气
        let diffuser = SCNBox(width: 1.46, height: 0.12, length: 0.10, chamferRadius: 0.03)
        diffuser.materials = [darkTrimMat]
        let diffNode = SCNNode(geometry: diffuser)
        diffNode.position = SCNVector3(0, spec.groundClearance + 0.08, rearZ + 0.02)
        car.addChildNode(diffNode)

        for side: Float in [-0.54, 0.54] {
            let tip = SCNBox(width: 0.20, height: 0.052, length: 0.08, chamferRadius: 0.022)
            tip.materials = [satinChromeMat]
            let tNode = SCNNode(geometry: tip)
            tNode.position = SCNVector3(side, spec.groundClearance + 0.085, rearZ - 0.02)
            car.addChildNode(tNode)
        }

        // 鲨鱼鳍天线
        let fin = SCNPyramid(width: 0.045, height: 0.085, length: 0.18)
        fin.materials = [glossBlackMat]
        let finNode = SCNNode(geometry: fin)
        finNode.position = SCNVector3(0, spec.cabinTopY - 0.01, -1.04)
        finNode.eulerAngles = SCNVector3(-0.22, 0, 0)
        car.addChildNode(finNode)

        // 7. 流线水滴型外后视镜与隐藏式门把手
        for side: Float in [-1, 1] {
            let arm = SCNBox(width: 0.14, height: 0.026, length: 0.06, chamferRadius: 0.01)
            arm.materials = [glossBlackMat]
            let armNode = SCNNode(geometry: arm)
            armNode.position = SCNVector3(side * (spec.wheelTrackHalf + 0.03), spec.bodyBeltY + 0.02, 0.62)
            armNode.eulerAngles = SCNVector3(0, side * -0.18, side * 0.12)
            car.addChildNode(armNode)

            let cap = SCNSphere(radius: 0.082)
            cap.materials = [paintMat]
            let capNode = SCNNode(geometry: cap)
            capNode.name = "paintPart"
            capNode.scale = SCNVector3(1.18, 0.56, 0.86)
            capNode.position = SCNVector3(side * (spec.wheelTrackHalf + 0.14), spec.bodyBeltY + 0.05, 0.59)
            car.addChildNode(capNode)

            // 隐藏式门把手细线
            for z: Float in [0.28, -0.58] {
                let handle = SCNBox(width: 0.016, height: 0.024, length: 0.16, chamferRadius: 0.008)
                handle.materials = [satinChromeMat]
                let hNode = SCNNode(geometry: handle)
                hNode.position = SCNVector3(side * (spec.wheelTrackHalf + 0.07), spec.bodyBeltY - 0.12, z)
                car.addChildNode(hNode)
            }
        }

        // 8. 四个精雕双色十辐轮毂 + 刹车盘 + 红卡钳 + 深色轮腔内衬
        let wheels: [(name: String, x: Float, z: Float)] = [
            ("wheel_FL", -spec.wheelTrackHalf, spec.wheelZFront),
            ("wheel_FR", spec.wheelTrackHalf, spec.wheelZFront),
            ("wheel_RL", -spec.wheelTrackHalf, spec.wheelZRear),
            ("wheel_RR", spec.wheelTrackHalf, spec.wheelZRear),
        ]
        for wheel in wheels {
            // 深色轮腔内衬，制造真实的轮拱凹陷深度
            let well = SCNCylinder(radius: CGFloat(spec.wheelRadius + 0.055), height: CGFloat(spec.wheelWidth + 0.10))
            well.radialSegmentCount = 32
            well.materials = [pbr(UIColor(white: 0.03, alpha: 1), roughness: 0.92, metalness: 0.05)]
            let wellNode = SCNNode(geometry: well)
            wellNode.position = SCNVector3(wheel.x * 0.91, spec.wheelRadius + 0.02, wheel.z)
            wellNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
            car.addChildNode(wellNode)

            let wheelNode = buildSculptedWheel(
                radius: spec.wheelRadius,
                width: spec.wheelWidth,
                at: SCNVector3(wheel.x, spec.wheelRadius, wheel.z),
                rightSide: wheel.x > 0
            )
            wheelNode.name = wheel.name
            car.addChildNode(wheelNode)
        }

        // 9. 空调座舱氛围光
        let cabinLight = SCNLight()
        cabinLight.type = .omni
        cabinLight.color = UIColor(red: 0.26, green: 0.72, blue: 1.0, alpha: 1)
        cabinLight.intensity = 0
        cabinLight.attenuationStartDistance = 0.25
        cabinLight.attenuationEndDistance = 2.8
        let cabinLightNode = SCNNode()
        cabinLightNode.light = cabinLight
        cabinLightNode.position = SCNVector3(0, spec.cabinTopY - 0.16, -0.18)
        cabinLightNode.name = "cabinLight"
        car.addChildNode(cabinLightNode)

        addStudio(to: scene, isDark: isDark)
        return scene
    }

    // MARK: - 光滑放样曲面构建器（带面积加权光滑法线）

    private static func buildLoftedBodyGeometry(spec: BodyProfileSpec) -> SCNGeometry {
        let halfL = spec.length * 0.5
        let b = spec.groundClearance
        let belt = spec.bodyBeltY
        let w = spec.wheelTrackHalf + 0.08

        // 控制断面（从车尾到车头）
        let controls: [BodyStation] = spec.isSedan
            ? [
                BodyStation(z: -halfL,        halfW: w * 0.74, bottomY: b + 0.16, beltY: belt - 0.02, deckY: belt + 0.02),
                BodyStation(z: -halfL + 0.20, halfW: w * 0.90, bottomY: b + 0.07, beltY: belt + 0.04, deckY: belt + 0.10),
                BodyStation(z: -1.78,         halfW: w * 0.97, bottomY: b + 0.02, beltY: belt + 0.05, deckY: belt + 0.12),
                BodyStation(z: -1.40,         halfW: w * 1.02, bottomY: b,        beltY: belt + 0.04, deckY: belt + 0.09),
                BodyStation(z: -0.75,         halfW: w * 0.99, bottomY: b,        beltY: belt + 0.02, deckY: belt + 0.06),
                BodyStation(z:  0.15,         halfW: w * 0.99, bottomY: b,        beltY: belt,        deckY: belt + 0.05),
                BodyStation(z:  0.88,         halfW: w * 1.00, bottomY: b,        beltY: belt - 0.01, deckY: belt + 0.05),
                BodyStation(z:  1.42,         halfW: w * 1.02, bottomY: b,        beltY: belt - 0.04, deckY: belt + 0.02),
                BodyStation(z:  1.96,         halfW: w * 0.93, bottomY: b + 0.02, beltY: belt - 0.13, deckY: belt - 0.09),
                BodyStation(z:  halfL - 0.16, halfW: w * 0.84, bottomY: b + 0.06, beltY: belt - 0.21, deckY: belt - 0.18),
                BodyStation(z:  halfL,        halfW: w * 0.68, bottomY: b + 0.13, beltY: belt - 0.28, deckY: belt - 0.27),
            ]
            : [
                BodyStation(z: -halfL,        halfW: w * 0.78, bottomY: b + 0.15, beltY: belt - 0.02, deckY: belt + 0.02),
                BodyStation(z: -halfL + 0.20, halfW: w * 0.92, bottomY: b + 0.06, beltY: belt + 0.04, deckY: belt + 0.09),
                BodyStation(z: -1.74,         halfW: w * 0.98, bottomY: b + 0.02, beltY: belt + 0.05, deckY: belt + 0.10),
                BodyStation(z: -1.36,         halfW: w * 1.03, bottomY: b,        beltY: belt + 0.04, deckY: belt + 0.09),
                BodyStation(z: -0.68,         halfW: w * 0.99, bottomY: b,        beltY: belt + 0.02, deckY: belt + 0.07),
                BodyStation(z:  0.22,         halfW: w * 0.99, bottomY: b,        beltY: belt + 0.01, deckY: belt + 0.06),
                BodyStation(z:  0.88,         halfW: w * 1.00, bottomY: b,        beltY: belt,        deckY: belt + 0.06),
                BodyStation(z:  1.38,         halfW: w * 1.03, bottomY: b,        beltY: belt - 0.02, deckY: belt + 0.04),
                BodyStation(z:  1.92,         halfW: w * 0.94, bottomY: b + 0.03, beltY: belt - 0.10, deckY: belt - 0.06),
                BodyStation(z:  halfL - 0.16, halfW: w * 0.85, bottomY: b + 0.08, beltY: belt - 0.18, deckY: belt - 0.15),
                BodyStation(z:  halfL,        halfW: w * 0.70, bottomY: b + 0.15, beltY: belt - 0.25, deckY: belt - 0.24),
            ]

        let samples = sampleBodyStations(controls, count: 44)
        var rings: [[SIMD3<Float>]] = []
        rings.reserveCapacity(samples.count)

        for st in samples {
            // 轮拱位置处下缘略微内收，避免车身侧面与轮胎穿插
            let dFront = abs(st.z - spec.wheelZFront)
            let dRear = abs(st.z - spec.wheelZRear)
            let wheelProx = max(
                max(0, 1 - dFront / (spec.wheelRadius + 0.12)),
                max(0, 1 - dRear / (spec.wheelRadius + 0.12))
            )
            let archTuck = wheelProx * wheelProx * 0.10
            let wBot = max(0.35, st.halfW * 0.86 - archTuck * 1.4)
            let wLow = max(0.40, st.halfW * 0.98 - archTuck)
            let wMid = st.halfW
            let wSh = st.halfW * 0.94
            let wTop = st.halfW * 0.78

            let y0 = st.bottomY
            let y1 = y0 + (st.beltY - y0) * 0.24
            let y2 = y0 + (st.beltY - y0) * 0.56
            let y3 = st.beltY
            let y4 = st.deckY - 0.02
            let y5 = st.deckY

            // 逆时针闭合截面（从 +Z 望去，16 个控制点）
            let ring: [SIMD3<Float>] = [
                SIMD3( 0,     y0, st.z),
                SIMD3( wBot,  y0 + 0.015, st.z),
                SIMD3( wLow,  y1, st.z),
                SIMD3( wMid,  y2, st.z),
                SIMD3( wSh,   y3, st.z),
                SIMD3( wTop,  y4, st.z),
                SIMD3( wTop * 0.48, y5 - 0.005, st.z),
                SIMD3( 0,     y5, st.z),
                SIMD3(-wTop * 0.48, y5 - 0.005, st.z),
                SIMD3(-wTop,  y4, st.z),
                SIMD3(-wSh,   y3, st.z),
                SIMD3(-wMid,  y2, st.z),
                SIMD3(-wLow,  y1, st.z),
                SIMD3(-wBot,  y0 + 0.015, st.z),
            ]
            rings.append(ring)
        }
        return loftClosedRings(rings)
    }

    private static func buildLoftedCabinGeometry(spec: BodyProfileSpec) -> SCNGeometry {
        let baseY = spec.bodyBeltY - 0.02
        let topY = spec.cabinTopY
        let w = spec.wheelTrackHalf * 0.90

        let controls: [CabinStation] = spec.isSedan
            ? [
                CabinStation(z: -1.84, baseHalfW: w * 0.80, roofHalfW: w * 0.64, baseY: baseY + 0.06, roofY: baseY + 0.14),
                CabinStation(z: -1.44, baseHalfW: w * 0.91, roofHalfW: w * 0.72, baseY: baseY + 0.04, roofY: topY - 0.13),
                CabinStation(z: -0.92, baseHalfW: w * 0.96, roofHalfW: w * 0.77, baseY: baseY + 0.02, roofY: topY - 0.02),
                CabinStation(z: -0.24, baseHalfW: w * 0.97, roofHalfW: w * 0.78, baseY: baseY,        roofY: topY),
                CabinStation(z:  0.22, baseHalfW: w * 0.95, roofHalfW: w * 0.75, baseY: baseY - 0.01, roofY: topY - 0.04),
                CabinStation(z:  0.86, baseHalfW: w * 0.88, roofHalfW: w * 0.70, baseY: baseY - 0.02, roofY: baseY + 0.07),
            ]
            : [
                CabinStation(z: -1.80, baseHalfW: w * 0.84, roofHalfW: w * 0.70, baseY: baseY + 0.06, roofY: baseY + 0.16),
                CabinStation(z: -1.46, baseHalfW: w * 0.94, roofHalfW: w * 0.77, baseY: baseY + 0.04, roofY: topY - 0.06),
                CabinStation(z: -0.96, baseHalfW: w * 0.98, roofHalfW: w * 0.81, baseY: baseY + 0.02, roofY: topY - 0.01),
                CabinStation(z: -0.22, baseHalfW: w * 0.98, roofHalfW: w * 0.82, baseY: baseY,        roofY: topY),
                CabinStation(z:  0.24, baseHalfW: w * 0.96, roofHalfW: w * 0.78, baseY: baseY,        roofY: topY - 0.04),
                CabinStation(z:  0.86, baseHalfW: w * 0.90, roofHalfW: w * 0.74, baseY: baseY - 0.01, roofY: baseY + 0.07),
            ]

        let samples = sampleCabinStations(controls, count: 28)
        var rings: [[SIMD3<Float>]] = []
        for st in samples {
            let midY = st.baseY + (st.roofY - st.baseY) * 0.54
            let midW = st.baseHalfW * 0.56 + st.roofHalfW * 0.44
            let crownY = st.roofY + 0.022
            let ring: [SIMD3<Float>] = [
                SIMD3( 0,              st.baseY, st.z),
                SIMD3( st.baseHalfW,   st.baseY, st.z),
                SIMD3( midW,           midY,     st.z),
                SIMD3( st.roofHalfW,   st.roofY, st.z),
                SIMD3( st.roofHalfW * 0.48, crownY - 0.005, st.z),
                SIMD3( 0,              crownY,   st.z),
                SIMD3(-st.roofHalfW * 0.48, crownY - 0.005, st.z),
                SIMD3(-st.roofHalfW,   st.roofY, st.z),
                SIMD3(-midW,           midY,     st.z),
                SIMD3(-st.baseHalfW,   st.baseY, st.z),
            ]
            rings.append(ring)
        }
        return loftClosedRings(rings)
    }

    private static func buildRoofCapGeometry(spec: BodyProfileSpec) -> SCNGeometry {
        let w = spec.wheelTrackHalf * 0.90 * (spec.isSedan ? 0.73 : 0.78)
        let y = spec.cabinTopY + 0.026
        let zRear: Float = spec.isSedan ? -1.16 : -1.38
        let zFront: Float = spec.isSedan ? 0.28 : 0.34
        let steps = 12
        var rings: [[SIMD3<Float>]] = []
        for i in 0..<steps {
            let t = Float(i) / Float(steps - 1)
            let z = zRear + (zFront - zRear) * t
            let arch = sin(t * Float.pi) * 0.024
            let hw = w * (0.94 + sin(t * Float.pi) * 0.06)
            let rY = y + arch - (spec.isSedan && t < 0.25 ? (0.25 - t) * 0.14 : 0)
            rings.append([
                SIMD3( 0,   rY - 0.025, z),
                SIMD3( hw,  rY - 0.015, z),
                SIMD3( hw * 0.55, rY + 0.012, z),
                SIMD3( 0,   rY + 0.018, z),
                SIMD3(-hw * 0.55, rY + 0.012, z),
                SIMD3(-hw,  rY - 0.015, z),
            ])
        }
        return loftClosedRings(rings)
    }

    private static func buildRoofArchRail(spec: BodyProfileSpec, side: Float) -> SCNGeometry {
        let w = spec.wheelTrackHalf * 0.90
        let baseY = spec.bodyBeltY
        let topY = spec.cabinTopY + 0.015
        let pts: [(z: Float, x: Float, y: Float)]
        if spec.isSedan {
            pts = [
                (z: -1.72, x: side * w * 0.82, y: baseY + 0.08),
                (z: -1.28, x: side * w * 0.73, y: topY - 0.08),
                (z: -0.68, x: side * w * 0.76, y: topY),
                (z:  0.26, x: side * w * 0.75, y: topY - 0.02),
                (z:  0.92, x: side * w * 0.87, y: baseY + 0.02),
            ]
        } else {
            pts = [
                (z: -1.68, x: side * w * 0.86, y: baseY + 0.10),
                (z: -1.38, x: side * w * 0.78, y: topY - 0.04),
                (z: -0.65, x: side * w * 0.80, y: topY),
                (z:  0.34, x: side * w * 0.78, y: topY - 0.02),
                (z:  0.94, x: side * w * 0.89, y: baseY + 0.03),
            ]
        }
        var rings: [[SIMD3<Float>]] = []
        let subSteps = 20
        for i in 0..<subSteps {
            let u = Float(i) / Float(subSteps - 1) * Float(pts.count - 1)
            let idx = min(pts.count - 2, Int(u))
            let f = u - Float(idx)
            let a = pts[idx], b = pts[idx + 1]
            let z = a.z + (b.z - a.z) * f
            let x = a.x + (b.x - a.x) * f
            let y = a.y + (b.y - a.y) * f
            let rx: Float = 0.032, ry: Float = 0.026
            rings.append([
                SIMD3(x, y - ry, z),
                SIMD3(x + rx, y, z),
                SIMD3(x, y + ry, z),
                SIMD3(x - rx, y, z),
            ])
        }
        return loftClosedRings(rings)
    }

    private static func buildCurvedLightBlade(
        halfWidth: Float,
        y: Float,
        centerZ: Float,
        curveBack: Float,
        height: Float
    ) -> SCNGeometry {
        let steps = 16
        var rings: [[SIMD3<Float>]] = []
        let hh = height * 0.5
        let depth: Float = 0.024
        for i in 0..<steps {
            let t = -1.0 + 2.0 * Float(i) / Float(steps - 1) // -1..1
            let x = t * halfWidth
            let z = centerZ - (t * t) * curveBack
            rings.append([
                SIMD3(x, y - hh, z - depth),
                SIMD3(x, y - hh, z + depth),
                SIMD3(x, y + hh, z + depth),
                SIMD3(x, y + hh, z - depth),
            ])
        }
        // Horizontal strip along X -> use double-sided emissive loft
        let geo = loftClosedRings(rings)
        return geo
    }

    private static func sampleBodyStations(_ controls: [BodyStation], count: Int) -> [BodyStation] {
        guard controls.count >= 2 else { return controls }
        let n = controls.count
        return (0..<count).map { i in
            let u = Float(i) / Float(count - 1) * Float(n - 1)
            let idx = min(n - 2, Int(u))
            let t = u - Float(idx)
            let p0 = controls[max(0, idx - 1)]
            let p1 = controls[idx]
            let p2 = controls[idx + 1]
            let p3 = controls[min(n - 1, idx + 2)]
            return BodyStation(
                z: catmull(p0.z, p1.z, p2.z, p3.z, t),
                halfW: catmull(p0.halfW, p1.halfW, p2.halfW, p3.halfW, t),
                bottomY: catmull(p0.bottomY, p1.bottomY, p2.bottomY, p3.bottomY, t),
                beltY: catmull(p0.beltY, p1.beltY, p2.beltY, p3.beltY, t),
                deckY: catmull(p0.deckY, p1.deckY, p2.deckY, p3.deckY, t)
            )
        }
    }

    private static func sampleCabinStations(_ controls: [CabinStation], count: Int) -> [CabinStation] {
        guard controls.count >= 2 else { return controls }
        let n = controls.count
        return (0..<count).map { i in
            let u = Float(i) / Float(count - 1) * Float(n - 1)
            let idx = min(n - 2, Int(u))
            let t = u - Float(idx)
            let p0 = controls[max(0, idx - 1)]
            let p1 = controls[idx]
            let p2 = controls[idx + 1]
            let p3 = controls[min(n - 1, idx + 2)]
            return CabinStation(
                z: catmull(p0.z, p1.z, p2.z, p3.z, t),
                baseHalfW: catmull(p0.baseHalfW, p1.baseHalfW, p2.baseHalfW, p3.baseHalfW, t),
                roofHalfW: catmull(p0.roofHalfW, p1.roofHalfW, p2.roofHalfW, p3.roofHalfW, t),
                baseY: catmull(p0.baseY, p1.baseY, p2.baseY, p3.baseY, t),
                roofY: catmull(p0.roofY, p1.roofY, p2.roofY, p3.roofY, t)
            )
        }
    }

    private static func catmull(_ p0: Float, _ p1: Float, _ p2: Float, _ p3: Float, _ t: Float) -> Float {
        let t2 = t * t
        let t3 = t2 * t
        return 0.5 * (
            (2 * p1)
            + (-p0 + p2) * t
            + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
            + (-p0 + 3 * p1 - 3 * p2 + p3) * t3
        )
    }

    /// 放样闭合截面数组为平滑顶点法线的 `SCNGeometry`（含前后封口）。
    private static func loftClosedRings(_ rings: [[SIMD3<Float>]]) -> SCNGeometry {
        guard rings.count >= 2, let m = rings.first?.count, m >= 3 else {
            return SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0)
        }
        let n = rings.count
        var vertices: [SIMD3<Float>] = []
        vertices.reserveCapacity(n * m + 2)
        for ring in rings { vertices.append(contentsOf: ring) }

        let rearCenterIdx = Int32(vertices.count)
        let rearCenter = rings[0].reduce(SIMD3<Float>.zero, +) / Float(m)
        vertices.append(rearCenter)

        let frontCenterIdx = Int32(vertices.count)
        let frontCenter = rings[n - 1].reduce(SIMD3<Float>.zero, +) / Float(m)
        vertices.append(frontCenter)

        var indices: [Int32] = []
        indices.reserveCapacity((n - 1) * m * 6 + m * 6)

        for s in 0..<(n - 1) {
            let row0 = Int32(s * m)
            let row1 = Int32((s + 1) * m)
            for k in 0..<m {
                let kNext = (k + 1) % m
                let p00 = row0 + Int32(k)
                let p01 = row0 + Int32(kNext)
                let p10 = row1 + Int32(k)
                let p11 = row1 + Int32(kNext)
                indices.append(contentsOf: [p00, p01, p10, p01, p11, p10])
            }
        }
        // 后封口（外法线 -Z）
        for k in 0..<m {
            let kNext = (k + 1) % m
            indices.append(contentsOf: [rearCenterIdx, Int32(kNext), Int32(k)])
        }
        // 前封口（外法线 +Z）
        let lastRow = Int32((n - 1) * m)
        for k in 0..<m {
            let kNext = (k + 1) % m
            indices.append(contentsOf: [frontCenterIdx, lastRow + Int32(k), lastRow + Int32(kNext)])
        }

        // 面积加权平滑顶点法线
        var normals = Array(repeating: SIMD3<Float>.zero, count: vertices.count)
        for i in stride(from: 0, to: indices.count, by: 3) {
            let i0 = Int(indices[i])
            let i1 = Int(indices[i + 1])
            let i2 = Int(indices[i + 2])
            let faceNormal = simd_cross(vertices[i1] - vertices[i0], vertices[i2] - vertices[i0])
            normals[i0] += faceNormal
            normals[i1] += faceNormal
            normals[i2] += faceNormal
        }
        for i in 0..<normals.count {
            let len = simd_length(normals[i])
            normals[i] = len > 1e-6 ? normals[i] / len : SIMD3<Float>(0, 1, 0)
        }

        let scnVerts = vertices.map { SCNVector3($0.x, $0.y, $0.z) }
        let scnNorms = normals.map { SCNVector3($0.x, $0.y, $0.z) }
        let vertSource = SCNGeometrySource(vertices: scnVerts)
        let normSource = SCNGeometrySource(normals: scnNorms)
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vertSource, normSource], elements: [element])
    }

    // MARK: - 精雕十辐双色轮毂 + 刹车盘 + 红卡钳

    private static func buildSculptedWheel(
        radius: Float,
        width: Float,
        at position: SCNVector3,
        rightSide: Bool
    ) -> SCNNode {
        let container = SCNNode()
        container.position = position

        let tyreMat = pbr(UIColor(white: 0.08, alpha: 1), roughness: 0.88, metalness: 0.05)
        let rimRadius = radius * 0.70

        // 主胎面 + 两侧圆润胎肩（避免圆柱生硬直角）
        let tread = SCNCylinder(radius: CGFloat(radius), height: CGFloat(width * 0.78))
        tread.radialSegmentCount = 40
        tread.materials = [tyreMat]
        let treadNode = SCNNode(geometry: tread)
        treadNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        container.addChildNode(treadNode)

        for sx: Float in [-width * 0.34, width * 0.34] {
            let shoulder = SCNTorus(ringRadius: CGFloat(radius - 0.048), pipeRadius: 0.048)
            shoulder.ringSegmentCount = 36
            shoulder.materials = [tyreMat]
            let sNode = SCNNode(geometry: shoulder)
            sNode.position = SCNVector3(sx, 0, 0)
            sNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
            container.addChildNode(sNode)
        }

        // 深枪灰轮毂内桶
        let barrel = SCNCylinder(radius: CGFloat(rimRadius), height: CGFloat(width * 0.86))
        barrel.radialSegmentCount = 36
        barrel.materials = [pbr(UIColor(white: 0.13, alpha: 1), roughness: 0.34, metalness: 0.78)]
        let barrelNode = SCNNode(geometry: barrel)
        barrelNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        container.addChildNode(barrelNode)

        // 通风金属刹车盘 + 红色运动卡钳
        let rotorX: Float = rightSide ? width * 0.18 : -width * 0.18
        let rotor = SCNCylinder(radius: CGFloat(rimRadius * 0.78), height: 0.022)
        rotor.radialSegmentCount = 28
        rotor.materials = [pbr(UIColor(white: 0.62, alpha: 1), roughness: 0.32, metalness: 0.90)]
        let rotorNode = SCNNode(geometry: rotor)
        rotorNode.position = SCNVector3(rotorX, 0, 0)
        rotorNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        container.addChildNode(rotorNode)

        let caliper = SCNBox(width: 0.052, height: CGFloat(rimRadius * 0.56), length: 0.085, chamferRadius: 0.02)
        caliper.materials = [pbr(UIColor(red: 0.88, green: 0.12, blue: 0.14, alpha: 1), roughness: 0.26, metalness: 0.36, clearCoat: 0.8)]
        let caliperNode = SCNNode(geometry: caliper)
        caliperNode.position = SCNVector3(rotorX + (rightSide ? 0.022 : -0.022), 0.04, -rimRadius * 0.52)
        container.addChildNode(caliperNode)

        // 外缘精车金属环 + 5 组 V 型双辐（10 辐精车双色轮毂）
        let outerX: Float = rightSide ? width * 0.46 : -width * 0.46
        let alloyMat = pbr(UIColor(white: 0.90, alpha: 1), roughness: 0.14, metalness: 0.95)
        let darkSpokeMat = pbr(UIColor(white: 0.18, alpha: 1), roughness: 0.28, metalness: 0.82)

        let rimRing = SCNTorus(ringRadius: CGFloat(rimRadius - 0.012), pipeRadius: 0.016)
        rimRing.ringSegmentCount = 40
        rimRing.materials = [alloyMat]
        let rimRingNode = SCNNode(geometry: rimRing)
        rimRingNode.position = SCNVector3(outerX, 0, 0)
        rimRingNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        container.addChildNode(rimRingNode)

        let spokeLen = CGFloat(rimRadius * 0.92)
        for i in 0..<5 {
            let baseAngle = Float(i) * (2 * Float.pi / 5)
            for offset: Float in [-0.14, 0.14] {
                let angle = baseAngle + offset
                let spoke = SCNBox(width: 0.018, height: spokeLen, length: 0.024, chamferRadius: 0.007)
                spoke.materials = [offset > 0 ? alloyMat : darkSpokeMat]
                let sNode = SCNNode(geometry: spoke)
                let midR = rimRadius * 0.48
                sNode.position = SCNVector3(
                    outerX - (rightSide ? 0.012 : -0.012),
                    cos(angle) * midR,
                    sin(angle) * midR
                )
                sNode.eulerAngles = SCNVector3(angle, 0, 0)
                container.addChildNode(sNode)
            }
        }

        // 中心徽标盖
        let hub = SCNCylinder(radius: CGFloat(rimRadius * 0.24), height: 0.032)
        hub.materials = [pbr(UIColor(white: 0.10, alpha: 1), roughness: 0.18, metalness: 0.84)]
        let hubNode = SCNNode(geometry: hub)
        hubNode.position = SCNVector3(outerX + (rightSide ? 0.004 : -0.004), 0, 0)
        hubNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        container.addChildNode(hubNode)

        return container
    }

    private static let cachedStudioReflection: UIImage = studioReflectionTexture()
    private static let cachedRadialShadow: UIImage = radialShadowTexture()

    /// 启动时后台预热反射与阴影贴图，切换非艾瑞泽 8 车型时 0 卡顿直接呈现。
    static func warmUpSharedTextures() {
        DispatchQueue.global(qos: .utility).async {
            _ = cachedStudioReflection
            _ = cachedRadialShadow
        }
    }

    // MARK: - 棚拍级展厅灯光、高分反射贴图与接触阴影

    private static func addStudio(to scene: SCNScene, isDark: Bool) {
        let root = scene.rootNode

        scene.lightingEnvironment.contents = cachedStudioReflection
        scene.lightingEnvironment.intensity = isDark ? 1.25 : 1.15

        let shadowFloor = SCNPlane(width: 24, height: 24)
        let shadowFloorMat = SCNMaterial()
        shadowFloorMat.lightingModel = .shadowOnly
        shadowFloorMat.writesToDepthBuffer = false
        shadowFloor.materials = [shadowFloorMat]
        let floorNode = SCNNode(geometry: shadowFloor)
        floorNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        floorNode.position = SCNVector3(0, 0, 0)
        root.addChildNode(floorNode)

        let contactPlane = SCNPlane(width: 3.1, height: 5.5)
        let contactMat = SCNMaterial()
        contactMat.diffuse.contents = cachedRadialShadow
        contactMat.lightingModel = .constant
        contactMat.writesToDepthBuffer = false
        contactPlane.materials = [contactMat]
        let contactNode = SCNNode(geometry: contactPlane)
        contactNode.name = "contactShadow"
        contactNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        contactNode.position = SCNVector3(0, 0.003, 0)
        contactNode.opacity = isDark ? 0.74 : 0.44
        root.addChildNode(contactNode)

        let camera = SCNCamera()
        camera.fieldOfView = 33
        camera.zNear = 0.2
        camera.zFar = 60
        camera.wantsHDR = false
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(4.75, 1.95, 6.15)
        cameraNode.look(at: SCNVector3(0, 0.68, 0))
        cameraNode.name = "camera"
        root.addChildNode(cameraNode)

        // 主顶棚柔光键光
        let key = SCNLight()
        key.type = .directional
        key.intensity = 1120
        key.color = UIColor(red: 1.0, green: 0.99, blue: 0.98, alpha: 1)
        key.castsShadow = true
        key.shadowMode = .deferred
        key.shadowRadius = 12
        key.shadowSampleCount = 12
        key.shadowColor = UIColor(white: 0, alpha: 0.24)
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-0.78, 0.56, 0)
        root.addChildNode(keyNode)

        // 柔和环境漫反射
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 340
        ambient.color = UIColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        root.addChildNode(ambientNode)

        // 冰蓝侧逆轮廓光，勾勒车身肩线与曲面反光
        let rim = SCNLight()
        rim.type = .omni
        rim.intensity = 620
        rim.color = UIColor(red: 0.64, green: 0.80, blue: 1.0, alpha: 1)
        let rimNode = SCNNode()
        rimNode.light = rim
        rimNode.position = SCNVector3(-4.8, 3.0, -4.4)
        root.addChildNode(rimNode)

        // 前侧补光，让车头格栅与轮毂立体清晰
        let fill = SCNLight()
        fill.type = .omni
        fill.intensity = 380
        fill.color = UIColor(red: 0.98, green: 0.96, blue: 0.94, alpha: 1)
        let fillNode = SCNNode()
        fillNode.light = fill
        fillNode.position = SCNVector3(4.2, 1.8, 4.6)
        root.addChildNode(fillNode)
    }

    // MARK: - 材质与高分棚拍反射贴图

    private static func pbr(
        _ color: UIColor,
        roughness: CGFloat,
        metalness: CGFloat,
        clearCoat: CGFloat = 0
    ) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.roughness.contents = roughness
        m.metalness.contents = metalness
        if clearCoat > 0 {
            m.clearCoat.contents = clearCoat
            m.clearCoatRoughness.contents = 0.06
        }
        return m
    }

    private static func emissiveMat(diffuse: UIColor, emission: UIColor, intensity: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = diffuse
        m.emission.contents = emission
        m.emission.intensity = intensity
        m.roughness.contents = 0.12
        m.metalness.contents = 0.22
        m.isDoubleSided = true
        return m
    }

    /// 1024×512 棚拍软箱环境反射贴图，为清漆车身与弧面玻璃提供锐利流动的高光带。
    private static func studioReflectionTexture() -> UIImage {
        let size = CGSize(width: 1024, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor(red: 0.96, green: 0.98, blue: 1.0, alpha: 1).cgColor,
                UIColor(red: 0.50, green: 0.58, blue: 0.72, alpha: 1).cgColor,
                UIColor(red: 0.16, green: 0.20, blue: 0.28, alpha: 1).cgColor,
                UIColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1).cgColor,
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.28, 0.55, 1.0]
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: 0, y: size.height),
                    options: []
                )
            }
            // 主顶棚长条柔光软箱
            UIColor.white.withAlphaComponent(0.95).setFill()
            UIBezierPath(roundedRect: CGRect(x: 80, y: 42, width: 380, height: 54), cornerRadius: 27).fill()
            UIBezierPath(roundedRect: CGRect(x: 560, y: 64, width: 360, height: 44), cornerRadius: 22).fill()
            // 水平腰线高光带（让车身侧面出现经典的汽车棚拍光影腰线）
            UIColor(red: 0.85, green: 0.92, blue: 1.0, alpha: 0.68).setFill()
            UIBezierPath(roundedRect: CGRect(x: 24, y: 186, width: 976, height: 22), cornerRadius: 11).fill()
            UIColor(red: 0.98, green: 0.92, blue: 0.86, alpha: 0.35).setFill()
            UIBezierPath(roundedRect: CGRect(x: 60, y: 238, width: 904, height: 10), cornerRadius: 5).fill()
        }
    }

    private static func radialShadowTexture() -> UIImage {
        let size = CGSize(width: 256, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor.black.withAlphaComponent(0.86).cgColor,
                UIColor.black.withAlphaComponent(0.42).cgColor,
                UIColor.black.withAlphaComponent(0.0).cgColor,
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.54, 1.0]
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) {
                cg.saveGState()
                cg.translateBy(x: size.width / 2, y: size.height / 2)
                cg.scaleBy(x: 0.5, y: 1.0)
                cg.drawRadialGradient(
                    gradient,
                    startCenter: .zero, startRadius: 12,
                    endCenter: .zero, endRadius: size.height * 0.48,
                    options: []
                )
                cg.restoreGState()
            }
        }
    }
}
