import SwiftUI
import SceneKit
import UIKit

/// 3D 交互展车台：支持 360° 水平 + 俯仰全方向无死角轨道查看、双指缩放与双击复位。
/// 优先加载 `customModelURL`（用户导入的 `.usdz`），其次加载 bundle 内 `car.usdz`，否则使用程序化 SUV。
struct CarSceneView: UIViewRepresentable {
    var customModelURL: URL? = nil
    let locked: Bool?
    let engineOn: Bool?
    let acOn: Bool?
    let isDark: Bool
    var resetTrigger: Int = 0

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: CGRect(x: 0, y: 0, width: 360, height: 240))
        let scene = Self.buildScene(customModelURL: customModelURL, isDark: isDark)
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
        context.coordinator.applyOrbit(animated: false)
        Self.applyDynamicState(to: scene, locked: locked, engineOn: engineOn, acOn: acOn, isDark: isDark)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if context.coordinator.lastModelURL != customModelURL {
            context.coordinator.lastModelURL = customModelURL
            let scene = Self.buildScene(customModelURL: customModelURL, isDark: isDark)
            view.scene = scene
            view.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
            context.coordinator.resetOrbit(animated: false)
        }
        guard let scene = view.scene else { return }
        if view.pointOfView == nil {
            view.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
        }
        if context.coordinator.lastIsDark != isDark {
            context.coordinator.lastIsDark = isDark
            Self.updatePalette(in: scene, isDark: isDark)
        }
        if context.coordinator.lastResetTrigger != resetTrigger {
            context.coordinator.lastResetTrigger = resetTrigger
            context.coordinator.resetOrbit(animated: true)
        }
        Self.applyDynamicState(to: scene, locked: locked, engineOn: engineOn, acOn: acOn, isDark: isDark)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject {
        weak var view: SCNView?
        static let defaultYaw: Float = 0.68
        static let defaultPitch: Float = 0.24
        static let defaultDistance: Float = 8.1

        private var yaw: Float = Coordinator.defaultYaw
        private var pitch: Float = Coordinator.defaultPitch
        private var distance: Float = Coordinator.defaultDistance
        private var lastTranslation = CGPoint.zero
        private var pinchStartDistance: Float = Coordinator.defaultDistance

        var lastResetTrigger = 0
        var lastIsDark = false
        var lastModelURL: URL?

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
                yaw -= dx * 4.8
                pitch = max(0.06, min(1.32, pitch + dy * 2.4))
                applyOrbit(animated: false)
            case .ended:
                let vx = Float(gesture.velocity(in: view).x) / Float(width)
                let inertia = max(-0.55, min(0.55, -vx * 0.12))
                yaw += inertia
                applyOrbit(animated: true, duration: 0.32)
            default:
                break
            }
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                pinchStartDistance = distance
            case .changed:
                let scale = max(0.5, min(2.0, Float(gesture.scale)))
                distance = max(5.2, min(11.0, pinchStartDistance / scale))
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
            distance = Self.defaultDistance
            applyOrbit(animated: animated, duration: 0.45)
        }

        func applyOrbit(animated: Bool, duration: CFTimeInterval = 0.35) {
            guard let camera = view?.scene?.rootNode.childNode(withName: "camera", recursively: true) else { return }
            let target = SCNVector3(0, 0.72, 0)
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
    }

    // MARK: - 状态联动

    private static func applyDynamicState(to scene: SCNScene, locked: Bool?, engineOn: Bool?, acOn: Bool?, isDark: Bool) {
        let root = scene.rootNode

        let drlBoost: CGFloat = (engineOn == true) ? 2.4 : (locked == false ? 1.5 : 0.75)
        for name in ["frontDRL", "headlampL", "headlampR"] {
            if let mat = root.childNode(withName: name, recursively: true)?.geometry?.firstMaterial {
                mat.emission.intensity = drlBoost
            }
        }

        if let mat = root.childNode(withName: "tailBar", recursively: true)?.geometry?.firstMaterial {
            mat.emission.intensity = engineOn == true ? 1.9 : 0.9
        }

        if let cabinLight = root.childNode(withName: "cabinLight", recursively: true)?.light {
            cabinLight.intensity = acOn == true ? 520 : 0
        }
        if let glassNode = root.childNode(withName: "cabinGlass", recursively: true) {
            glassNode.opacity = acOn == true ? 0.86 : 0.97
        }

        if let ringMat = root.childNode(withName: "stageRing", recursively: true)?.geometry?.firstMaterial {
            let color: UIColor
            if engineOn == true {
                color = UIColor(red: 0.98, green: 0.62, blue: 0.18, alpha: isDark ? 0.42 : 0.28)
            } else if acOn == true {
                color = UIColor(red: 0.28, green: 0.62, blue: 1.0, alpha: isDark ? 0.45 : 0.30)
            } else if locked == false {
                color = UIColor(red: 0.96, green: 0.54, blue: 0.16, alpha: isDark ? 0.32 : 0.22)
            } else {
                color = isDark
                    ? UIColor(red: 0.38, green: 0.56, blue: 1.0, alpha: 0.22)
                    : UIColor(red: 0.14, green: 0.32, blue: 0.86, alpha: 0.14)
            }
            ringMat.diffuse.contents = color
            ringMat.emission.contents = color
        }
    }

    private static func updatePalette(in scene: SCNScene, isDark: Bool) {
        scene.lightingEnvironment.intensity = isDark ? 1.15 : 1.05
        let paint = bodyPaintColor(isDark: isDark)
        for node in scene.rootNode.childNodes(passingTest: { node, _ in node.name == "paintPart" }) {
            node.geometry?.firstMaterial?.diffuse.contents = paint
        }
        if let shadowDisc = scene.rootNode.childNode(withName: "contactShadow", recursively: true) {
            shadowDisc.opacity = isDark ? 0.72 : 0.42
        }
    }

    private static func bodyPaintColor(isDark: Bool) -> UIColor {
        isDark
            ? UIColor(red: 0.78, green: 0.82, blue: 0.89, alpha: 1)
            : UIColor(red: 0.86, green: 0.89, blue: 0.94, alpha: 1)
    }

    // MARK: - 场景构造

    static func buildScene(customModelURL: URL? = nil, isDark: Bool) -> SCNScene {
        if let url = customModelURL ?? Bundle.main.url(forResource: "car", withExtension: "usdz"),
           let scene = try? SCNScene(url: url, options: [.checkConsistency: true]) {
            decorateLoadedScene(scene, isDark: isDark)
            return scene
        }
        return proceduralSUVScene(isDark: isDark)
    }

    private static func decorateLoadedScene(_ scene: SCNScene, isDark: Bool) {
        let root = scene.rootNode
        let car = SCNNode()
        car.name = "car"

        let bounds = root.boundingBox
        let size = SCNVector3(
            bounds.max.x - bounds.min.x,
            bounds.max.y - bounds.min.y,
            bounds.max.z - bounds.min.z)
        let longest = max(size.x, max(size.y, size.z))
        let scale: Float = longest > 0 ? 4.4 / longest : 1

        for child in root.childNodes {
            child.removeFromParentNode()
            car.addChildNode(child)
        }
        car.scale = SCNVector3(scale, scale, scale)
        car.position = SCNVector3(
            -(bounds.min.x + bounds.max.x) / 2 * scale,
            -bounds.min.y * scale,
            -(bounds.min.z + bounds.max.z) / 2 * scale)
        root.addChildNode(car)
        addStudio(to: scene, isDark: isDark)
    }

    /// 精确居中的默认程序化 SUV（长 4.4m × 宽 1.90m × 高 1.60m，+Z 朝车头）。
    private static func proceduralSUVScene(isDark: Bool) -> SCNScene {
        let scene = SCNScene()
        let root = scene.rootNode

        let paintMat = pbr(bodyPaintColor(isDark: isDark), roughness: 0.22, metalness: 0.68, clearCoat: 0.9)
        let darkTrimMat = pbr(UIColor(white: 0.11, alpha: 1), roughness: 0.58, metalness: 0.18)
        let glossBlackMat = pbr(UIColor(white: 0.06, alpha: 1), roughness: 0.10, metalness: 0.45, clearCoat: 1.0)
        let chromeMat = pbr(UIColor(white: 0.86, alpha: 1), roughness: 0.15, metalness: 0.95)
        let glassMat = pbr(UIColor(red: 0.06, green: 0.09, blue: 0.14, alpha: 1), roughness: 0.05, metalness: 0.85, clearCoat: 1.0)

        let car = SCNNode()
        car.name = "car"
        root.addChildNode(car)

        func addBox(
            _ w: CGFloat, _ h: CGFloat, _ l: CGFloat,
            chamfer: CGFloat = 0.04,
            mat: SCNMaterial,
            at pos: SCNVector3,
            rot: SCNVector3 = SCNVector3Zero,
            name: String? = nil
        ) -> SCNNode {
            let safeChamfer = min(chamfer, min(w, min(h, l)) * 0.45)
            let box = SCNBox(width: w, height: h, length: l, chamferRadius: safeChamfer)
            box.materials = [mat]
            let node = SCNNode(geometry: box)
            node.position = pos
            node.eulerAngles = rot
            node.name = name
            car.addChildNode(node)
            return node
        }

        // 底盘与防擦护板
        _ = addBox(1.82, 0.20, 4.24, chamfer: 0.08, mat: darkTrimMat, at: SCNVector3(0, 0.34, 0))
        _ = addBox(1.48, 0.07, 0.16, chamfer: 0.03, mat: chromeMat, at: SCNVector3(0, 0.28, 2.13))
        _ = addBox(1.48, 0.08, 0.14, chamfer: 0.03, mat: chromeMat, at: SCNVector3(0, 0.30, -2.14))
        for side: Float in [-0.935, 0.935] {
            _ = addBox(0.03, 0.045, 2.10, chamfer: 0.015, mat: chromeMat, at: SCNVector3(side, 0.36, -0.02))
        }

        // 主车身与引擎盖/肩线
        _ = addBox(1.88, 0.56, 4.34, chamfer: 0.16, mat: paintMat, at: SCNVector3(0, 0.70, 0), name: "paintPart")
        _ = addBox(1.70, 0.22, 1.46, chamfer: 0.10, mat: paintMat,
                   at: SCNVector3(0, 0.96, 1.38), rot: SCNVector3(0.085, 0, 0), name: "paintPart")
        _ = addBox(1.82, 0.24, 0.84, chamfer: 0.10, mat: paintMat,
                   at: SCNVector3(0, 0.99, -1.72), rot: SCNVector3(-0.04, 0, 0), name: "paintPart")
        for side: Float in [-0.88, 0.88] {
            _ = addBox(0.18, 0.34, 1.05, chamfer: 0.08, mat: paintMat, at: SCNVector3(side, 0.64, 1.32), name: "paintPart")
            _ = addBox(0.18, 0.36, 1.08, chamfer: 0.08, mat: paintMat, at: SCNVector3(side, 0.66, -1.32), name: "paintPart")
        }

        // 座舱玻璃与车顶
        _ = addBox(1.56, 0.50, 2.08, chamfer: 0.14, mat: glassMat, at: SCNVector3(0, 1.21, -0.26), name: "cabinGlass")
        _ = addBox(1.50, 0.06, 0.88, chamfer: 0.02, mat: glassMat,
                   at: SCNVector3(0, 1.24, 0.82), rot: SCNVector3(0.58, 0, 0))
        _ = addBox(1.48, 0.28, 0.56, chamfer: 0.06, mat: glassMat, at: SCNVector3(0, 1.12, 0.68))
        _ = addBox(1.46, 0.06, 0.72, chamfer: 0.02, mat: glassMat,
                   at: SCNVector3(0, 1.26, -1.36), rot: SCNVector3(-0.62, 0, 0))
        _ = addBox(1.44, 0.28, 0.44, chamfer: 0.06, mat: glassMat, at: SCNVector3(0, 1.12, -1.24))
        _ = addBox(1.48, 0.09, 2.02, chamfer: 0.04, mat: glossBlackMat, at: SCNVector3(0, 1.50, -0.26))
        for side: Float in [-0.70, 0.70] {
            _ = addBox(0.08, 0.055, 1.98, chamfer: 0.022, mat: paintMat, at: SCNVector3(side, 1.50, -0.26), name: "paintPart")
            _ = addBox(0.036, 0.04, 1.66, chamfer: 0.014, mat: chromeMat, at: SCNVector3(side * 0.91, 1.55, -0.30))
        }
        _ = addBox(1.44, 0.065, 0.26, chamfer: 0.025, mat: glossBlackMat,
                   at: SCNVector3(0, 1.49, -1.36), rot: SCNVector3(0.10, 0, 0))
        _ = addBox(0.045, 0.075, 0.16, chamfer: 0.018, mat: glossBlackMat,
                   at: SCNVector3(0, 1.57, -1.12), rot: SCNVector3(-0.22, 0, 0))
        for side: Float in [-0.84, 0.84] {
            _ = addBox(0.024, 0.026, 2.30, chamfer: 0.01, mat: chromeMat, at: SCNVector3(side, 0.99, -0.24))
        }

        // 前脸格栅与贯穿式灯组
        _ = addBox(1.18, 0.34, 0.08, chamfer: 0.03, mat: glossBlackMat, at: SCNVector3(0, 0.62, 2.15))
        for y: Float in [0.76, 0.67, 0.58, 0.49] {
            let w: CGFloat = y == 0.76 ? 1.16 : (y == 0.49 ? 1.00 : 1.08)
            _ = addBox(w, 0.018, 0.04, chamfer: 0.008, mat: chromeMat, at: SCNVector3(0, y, 2.18))
        }
        let drlMat = emissiveMat(
            diffuse: UIColor(white: 0.96, alpha: 1),
            emission: UIColor(red: 0.88, green: 0.95, blue: 1.0, alpha: 1),
            intensity: 1.1)
        _ = addBox(1.66, 0.038, 0.06, chamfer: 0.016, mat: drlMat, at: SCNVector3(0, 0.87, 2.15), name: "frontDRL")
        for (side, name): (Float, String) in [(-0.68, "headlampL"), (0.68, "headlampR")] {
            let lampMat = emissiveMat(
                diffuse: UIColor(white: 0.95, alpha: 1),
                emission: UIColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 1),
                intensity: 1.2)
            _ = addBox(0.32, 0.08, 0.08, chamfer: 0.03, mat: lampMat, at: SCNVector3(side, 0.78, 2.14), name: name)
        }

        // 贯穿式尾灯与排气
        let tailMat = emissiveMat(
            diffuse: UIColor(red: 0.60, green: 0.05, blue: 0.08, alpha: 1),
            emission: UIColor(red: 1.0, green: 0.12, blue: 0.14, alpha: 1),
            intensity: 1.0)
        _ = addBox(1.68, 0.065, 0.06, chamfer: 0.024, mat: tailMat, at: SCNVector3(0, 0.93, -2.16), name: "tailBar")
        _ = addBox(0.46, 0.026, 0.04, chamfer: 0.01, mat: tailMat, at: SCNVector3(0, 1.50, -1.52))
        for side: Float in [-0.56, 0.56] {
            _ = addBox(0.20, 0.065, 0.10, chamfer: 0.025, mat: chromeMat, at: SCNVector3(side, 0.30, -2.17))
        }

        // 外后视镜与门把手
        for side: Float in [-1.03, 1.03] {
            _ = addBox(0.14, 0.04, 0.08, chamfer: 0.015, mat: glossBlackMat,
                       at: SCNVector3(side > 0 ? 0.92 : -0.92, 1.04, 0.64))
            _ = addBox(0.20, 0.10, 0.14, chamfer: 0.04, mat: paintMat,
                       at: SCNVector3(side, 1.06, 0.62), name: "paintPart")
        }
        for side: Float in [-0.945, 0.945] {
            for z: Float in [0.34, -0.58] {
                _ = addBox(0.022, 0.032, 0.17, chamfer: 0.01, mat: chromeMat, at: SCNVector3(side, 0.86, z))
            }
        }

        // 四轮与上半弧轮眉
        for (x, z): (Float, Float) in [(-0.91, 1.32), (0.91, 1.32), (-0.91, -1.32), (0.91, -1.32)] {
            car.addChildNode(buildWheel(at: SCNVector3(x, 0.38, z), rightSide: x > 0))
            car.addChildNode(buildWheelArch(at: SCNVector3(x > 0 ? 0.94 : -0.94, 0.39, z), mat: darkTrimMat))
        }

        // 空调氛围光
        let cabinLight = SCNLight()
        cabinLight.type = .omni
        cabinLight.color = UIColor(red: 0.35, green: 0.72, blue: 1.0, alpha: 1)
        cabinLight.intensity = 0
        cabinLight.attenuationStartDistance = 0.3
        cabinLight.attenuationEndDistance = 2.6
        let cabinLightNode = SCNNode()
        cabinLightNode.light = cabinLight
        cabinLightNode.position = SCNVector3(0, 1.34, -0.20)
        cabinLightNode.name = "cabinLight"
        car.addChildNode(cabinLightNode)

        addStudio(to: scene, isDark: isDark)
        return scene
    }

    private static func buildWheel(at position: SCNVector3, rightSide: Bool) -> SCNNode {
        let container = SCNNode()
        container.position = position

        let tyre = SCNCylinder(radius: 0.38, height: 0.25)
        tyre.radialSegmentCount = 36
        tyre.materials = [pbr(UIColor(white: 0.09, alpha: 1), roughness: 0.86, metalness: 0.06)]
        let tyreNode = SCNNode(geometry: tyre)
        tyreNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        container.addChildNode(tyreNode)

        let barrel = SCNCylinder(radius: 0.26, height: 0.262)
        barrel.radialSegmentCount = 30
        barrel.materials = [pbr(UIColor(white: 0.16, alpha: 1), roughness: 0.38, metalness: 0.72)]
        let barrelNode = SCNNode(geometry: barrel)
        barrelNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        container.addChildNode(barrelNode)

        let outerX: Float = rightSide ? 0.128 : -0.128
        let alloyMat = pbr(UIColor(white: 0.86, alpha: 1), roughness: 0.16, metalness: 0.94)
        let rimRing = SCNTorus(ringRadius: 0.255, pipeRadius: 0.018)
        rimRing.materials = [alloyMat]
        let rimRingNode = SCNNode(geometry: rimRing)
        rimRingNode.position = SCNVector3(outerX, 0, 0)
        rimRingNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        container.addChildNode(rimRingNode)

        for i in 0..<5 {
            let angle = Float(i) * (Float.pi / 5)
            let spoke = SCNBox(width: 0.022, height: 0.49, length: 0.044, chamferRadius: 0.008)
            spoke.materials = [alloyMat]
            let spokeNode = SCNNode(geometry: spoke)
            spokeNode.position = SCNVector3(outerX, 0, 0)
            spokeNode.eulerAngles = SCNVector3(angle, 0, 0)
            container.addChildNode(spokeNode)
        }

        let hub = SCNCylinder(radius: 0.062, height: 0.028)
        hub.materials = [pbr(UIColor(white: 0.12, alpha: 1), roughness: 0.2, metalness: 0.8)]
        let hubNode = SCNNode(geometry: hub)
        hubNode.position = SCNVector3(outerX + (rightSide ? 0.006 : -0.006), 0, 0)
        hubNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        container.addChildNode(hubNode)

        let caliper = SCNBox(width: 0.05, height: 0.14, length: 0.08, chamferRadius: 0.016)
        caliper.materials = [pbr(UIColor(red: 0.86, green: 0.10, blue: 0.12, alpha: 1), roughness: 0.32, metalness: 0.38)]
        let caliperNode = SCNNode(geometry: caliper)
        caliperNode.position = SCNVector3(rightSide ? 0.06 : -0.06, 0.05, -0.14)
        container.addChildNode(caliperNode)

        return container
    }

    private static func buildWheelArch(at center: SCNVector3, mat: SCNMaterial) -> SCNNode {
        let arch = SCNNode()
        arch.position = center
        let segments = 9
        let radius: Float = 0.435
        for i in 0..<segments {
            let t = Float(i) / Float(segments - 1)
            let angle = -0.12 * Float.pi + t * 1.24 * Float.pi
            let seg = SCNBox(width: 0.075, height: 0.055, length: 0.19, chamferRadius: 0.02)
            seg.materials = [mat]
            let node = SCNNode(geometry: seg)
            node.position = SCNVector3(0, sin(angle) * radius, cos(angle) * radius)
            node.eulerAngles = SCNVector3(-angle + Float.pi / 2, 0, 0)
            arch.addChildNode(node)
        }
        return arch
    }

    // MARK: - 展厅灯光、环境反射与透明地面阴影

    private static func addStudio(to scene: SCNScene, isDark: Bool) {
        let root = scene.rootNode

        scene.lightingEnvironment.contents = studioReflectionTexture()
        scene.lightingEnvironment.intensity = isDark ? 1.15 : 1.05

        let shadowFloor = SCNPlane(width: 24, height: 24)
        let shadowFloorMat = SCNMaterial()
        shadowFloorMat.lightingModel = .shadowOnly
        shadowFloorMat.writesToDepthBuffer = false
        shadowFloor.materials = [shadowFloorMat]
        let floorNode = SCNNode(geometry: shadowFloor)
        floorNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        floorNode.position = SCNVector3(0, 0, 0)
        root.addChildNode(floorNode)

        let contactPlane = SCNPlane(width: 3.1, height: 5.4)
        let contactMat = SCNMaterial()
        contactMat.diffuse.contents = radialShadowTexture()
        contactMat.lightingModel = .constant
        contactMat.writesToDepthBuffer = false
        contactPlane.materials = [contactMat]
        let contactNode = SCNNode(geometry: contactPlane)
        contactNode.name = "contactShadow"
        contactNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        contactNode.position = SCNVector3(0, 0.004, 0)
        contactNode.opacity = isDark ? 0.72 : 0.42
        root.addChildNode(contactNode)

        let ring = SCNTorus(ringRadius: 2.58, pipeRadius: 0.012)
        ring.ringSegmentCount = 72
        let ringMat = SCNMaterial()
        ringMat.lightingModel = .constant
        ringMat.diffuse.contents = UIColor(red: 0.25, green: 0.48, blue: 1.0, alpha: 0.22)
        ringMat.emission.contents = UIColor(red: 0.25, green: 0.48, blue: 1.0, alpha: 0.22)
        ring.materials = [ringMat]
        let ringNode = SCNNode(geometry: ring)
        ringNode.name = "stageRing"
        ringNode.position = SCNVector3(0, 0.01, 0)
        root.addChildNode(ringNode)

        let camera = SCNCamera()
        camera.fieldOfView = 34
        camera.zNear = 0.2
        camera.zFar = 60
        camera.wantsHDR = false
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(4.95, 2.05, 6.35)
        cameraNode.look(at: SCNVector3(0, 0.72, 0))
        cameraNode.name = "camera"
        root.addChildNode(cameraNode)

        let key = SCNLight()
        key.type = .directional
        key.intensity = 1050
        key.color = UIColor(red: 1.0, green: 0.99, blue: 0.97, alpha: 1)
        key.castsShadow = true
        key.shadowMode = .deferred
        key.shadowRadius = 10
        key.shadowSampleCount = 12
        key.shadowColor = UIColor(white: 0, alpha: 0.26)
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-0.82, 0.58, 0)
        root.addChildNode(keyNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 320
        ambient.color = UIColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        root.addChildNode(ambientNode)

        let rim = SCNLight()
        rim.type = .omni
        rim.intensity = 520
        rim.color = UIColor(red: 0.62, green: 0.78, blue: 1.0, alpha: 1)
        let rimNode = SCNNode()
        rimNode.light = rim
        rimNode.position = SCNVector3(-4.5, 3.2, -4.6)
        root.addChildNode(rimNode)
    }

    // MARK: - 材质与贴图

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
            m.clearCoatRoughness.contents = 0.08
        }
        return m
    }

    private static func emissiveMat(diffuse: UIColor, emission: UIColor, intensity: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = diffuse
        m.emission.contents = emission
        m.emission.intensity = intensity
        m.roughness.contents = 0.15
        m.metalness.contents = 0.2
        return m
    }

    private static func studioReflectionTexture() -> UIImage {
        let size = CGSize(width: 256, height: 128)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 1).cgColor,
                UIColor(red: 0.42, green: 0.49, blue: 0.62, alpha: 1).cgColor,
                UIColor(red: 0.14, green: 0.17, blue: 0.24, alpha: 1).cgColor,
                UIColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1).cgColor,
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.28, 0.56, 1.0]
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: 0, y: size.height),
                    options: [])
            }
            UIColor.white.withAlphaComponent(0.92).setFill()
            UIBezierPath(roundedRect: CGRect(x: 24, y: 12, width: 88, height: 14), cornerRadius: 7).fill()
            UIBezierPath(roundedRect: CGRect(x: 144, y: 18, width: 86, height: 12), cornerRadius: 6).fill()
            UIColor(red: 0.75, green: 0.86, blue: 1.0, alpha: 0.55).setFill()
            UIBezierPath(roundedRect: CGRect(x: 12, y: 46, width: 232, height: 6), cornerRadius: 3).fill()
        }
    }

    private static func radialShadowTexture() -> UIImage {
        let size = CGSize(width: 128, height: 256)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor.black.withAlphaComponent(0.85).cgColor,
                UIColor.black.withAlphaComponent(0.45).cgColor,
                UIColor.black.withAlphaComponent(0.0).cgColor,
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.52, 1.0]
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) {
                cg.saveGState()
                cg.translateBy(x: size.width / 2, y: size.height / 2)
                cg.scaleBy(x: 0.5, y: 1.0)
                cg.drawRadialGradient(
                    gradient,
                    startCenter: .zero, startRadius: 8,
                    endCenter: .zero, endRadius: size.height * 0.48,
                    options: [])
                cg.restoreGState()
            }
        }
    }
}
