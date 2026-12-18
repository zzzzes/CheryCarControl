import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import UIKit
import Vision

/// 每辆车自定义外观模式，持久化在本地 `Application Support/VehicleMedia/<vin>/`。
enum VehicleVisual: Equatable {
    case default3D
    case customUSDZ(URL)
    case turntable([URL])
    case singlePhoto(URL, isCutout: Bool)

    var badgeText: String {
        switch self {
        case .default3D: return "内置 3D"
        case .customUSDZ: return "3D 模型"
        case .turntable(let frames): return "360° 实拍 (\(frames.count)帧)"
        case .singlePhoto(_, let isCutout): return isCutout ? "AI 抠图真车" : "实拍照片"
        }
    }

    var hintText: String {
        switch self {
        case .default3D, .customUSDZ:
            return "360° 任意拖动 · 双指缩放"
        case .turntable:
            return "左右拖动 360° 旋转真车"
        case .singlePhoto(_, let isCutout):
            return isCutout ? "AI 自动去背景 · 换绕车视频可 360° 转动" : "导入绕车视频或 USDZ 可 360° 转动"
        }
    }
}

/// 管理单辆车的自定义图片（含 iOS 17+ Vision AI 自动抠图）、绕车视频 360° 抽帧与 `.usdz` 3D 模型。
enum VehicleVisualStore {
    private static let ciContext = CIContext(options: nil)

    private static let rootDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("VehicleMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func carDir(for vin: String) -> URL {
        let safe = vin.filter { $0.isLetter || $0.isNumber }
        let dir = rootDir.appendingPathComponent(safe.isEmpty ? "default" : safe, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func load(for vin: String) -> VehicleVisual {
        let dir = carDir(for: vin)
        let usdz = dir.appendingPathComponent("model.usdz")
        if FileManager.default.fileExists(atPath: usdz.path) {
            return .customUSDZ(usdz)
        }
        let framesDir = dir.appendingPathComponent("frames", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(
            at: framesDir,
            includingPropertiesForKeys: nil
        ) {
            let sorted = files
                .filter { ["jpg", "png"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if sorted.count >= 2 {
                return .turntable(sorted)
            }
        }
        let cutout = dir.appendingPathComponent("cutout.png")
        if FileManager.default.fileExists(atPath: cutout.path) {
            return .singlePhoto(cutout, isCutout: true)
        }
        let photo = dir.appendingPathComponent("photo.jpg")
        if FileManager.default.fileExists(atPath: photo.path) {
            return .singlePhoto(photo, isCutout: false)
        }
        return .default3D
    }

    static func clear(for vin: String) {
        let dir = carDir(for: vin)
        if let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for item in items { try? FileManager.default.removeItem(at: item) }
        }
    }

    /// 保存单张或多张实拍照片：
    /// - 1 张：支持 iOS 17+ 本机 Vision AI 自动去背景，变成棚拍级悬浮真车
    /// - 2+ 张：自动作为 360° 旋转帧序列
    static func savePhotos(_ images: [UIImage], for vin: String, autoCutout: Bool = true) throws -> VehicleVisual {
        guard !images.isEmpty else { return .default3D }
        clear(for: vin)
        let dir = carDir(for: vin)

        if images.count == 1 {
            let normalized = normalizedImage(images[0], maxDimension: 1280)
            if autoCutout, let cutoutImage = extractSubjectCutout(from: normalized),
               let pngData = cutoutImage.pngData() {
                let target = dir.appendingPathComponent("cutout.png")
                try pngData.write(to: target, options: .atomic)
                return .singlePhoto(target, isCutout: true)
            }
            let target = dir.appendingPathComponent("photo.jpg")
            guard let data = normalized.jpegData(compressionQuality: 0.85) else {
                throw StoreError.encodeFailed
            }
            try data.write(to: target, options: .atomic)
            return .singlePhoto(target, isCutout: false)
        }

        let framesDir = dir.appendingPathComponent("frames", isDirectory: true)
        try FileManager.default.createDirectory(at: framesDir, withIntermediateDirectories: true)
        var urls: [URL] = []
        for (idx, image) in images.prefix(48).enumerated() {
            let scaled = normalizedImage(image, maxDimension: 960)
            guard let data = scaled.jpegData(compressionQuality: 0.78) else { continue }
            let file = framesDir.appendingPathComponent(String(format: "frame_%03d.jpg", idx))
            try data.write(to: file, options: .atomic)
            urls.append(file)
        }
        guard urls.count >= 2 else { throw StoreError.encodeFailed }
        return .turntable(urls)
    }

    /// 从绕车拍摄的一段短视频中均匀抽取 36 帧，生成丝滑 360° 真车转盘。
    static func saveTurntableVideo(from videoURL: URL, for vin: String, frameCount: Int = 36) async throws -> VehicleVisual {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0.3 else { throw StoreError.invalidVideo }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 640)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.08, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.08, preferredTimescale: 600)

        let targetCount = max(12, min(48, frameCount))
        var images: [UIImage] = []
        images.reserveCapacity(targetCount)

        for i in 0..<targetCount {
            let fraction = Double(i) / Double(targetCount)
            let time = CMTime(seconds: seconds * fraction, preferredTimescale: 600)
            if let cg = try? generator.copyCGImage(at: time, actualTime: nil) {
                images.append(UIImage(cgImage: cg))
            }
        }
        guard images.count >= 4 else { throw StoreError.extractFailed }
        return try savePhotos(images, for: vin, autoCutout: false)
    }

    /// 导入本地 `.usdz` 3D 车模文件。
    static func saveUSDZ(from sourceURL: URL, for vin: String) throws -> VehicleVisual {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }
        clear(for: vin)
        let target = carDir(for: vin).appendingPathComponent("model.usdz")
        let data = try Data(contentsOf: sourceURL)
        try data.write(to: target, options: .atomic)
        return .customUSDZ(target)
    }

    /// 使用 iOS 17+ Vision 离线主体抠图，把实拍真车从背景中干净分离并裁切紧致边界。
    private static func extractSubjectCutout(from image: UIImage) -> UIImage? {
        guard #available(iOS 17.0, *), let cgImage = image.cgImage else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first,
                  !observation.allInstances.isEmpty else { return nil }
            let maskBuffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances,
                from: handler)
            let inputCI = CIImage(cgImage: cgImage)
            let maskCI = CIImage(cvPixelBuffer: maskBuffer)
            let filter = CIFilter.blendWithMask()
            filter.inputImage = inputCI
            filter.maskImage = maskCI
            filter.backgroundImage = CIImage.empty()
            guard let output = filter.outputImage,
                  let outCG = ciContext.createCGImage(output, from: inputCI.extent) else { return nil }
            return trimTransparentBounds(UIImage(cgImage: outCG))
        } catch {
            return nil
        }
    }

    /// 裁切抠图四周多余的透明留白，让悬浮车辆在展台上比例饱满居中。
    private static func trimTransparentBounds(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage,
              let data = cg.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else { return image }
        let width = cg.width
        let height = cg.height
        let bytesPerRow = cg.bytesPerRow
        let bpp = cg.bitsPerPixel / 8
        guard bpp >= 4 else { return image }

        var minX = width, maxX = 0, minY = height, maxY = 0
        for y in stride(from: 0, to: height, by: 2) {
            let rowOffset = y * bytesPerRow
            for x in stride(from: 0, to: width, by: 2) {
                if ptr[rowOffset + x * bpp + 3] > 24 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX > minX + 10, maxY > minY + 10 else { return image }
        let pad = 8
        let rect = CGRect(
            x: max(0, minX - pad),
            y: max(0, minY - pad),
            width: min(width, maxX + pad) - max(0, minX - pad),
            height: min(height, maxY + pad) - max(0, minY - pad)
        )
        guard let cropped = cg.cropping(to: rect) else { return image }
        return UIImage(cgImage: cropped)
    }

    private static func normalizedImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        let scale = longest > maxDimension ? maxDimension / longest : 1
        let targetSize = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    enum StoreError: LocalizedError {
        case encodeFailed, invalidVideo, extractFailed
        var errorDescription: String? {
            switch self {
            case .encodeFailed: return "图片编码失败，请换一张重试"
            case .invalidVideo: return "视频时长过短，请录制 3–10 秒绕车视频"
            case .extractFailed: return "无法从该视频提取画面帧"
            }
        }
    }
}
