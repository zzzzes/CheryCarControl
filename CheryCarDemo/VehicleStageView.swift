import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// 无边框悬浮展车舞台：直接融入页面顶部的极简画布，无多余矩形卡片框和杂乱遮罩。
struct VehicleStageView: View {
    let visual: VehicleVisual
    let locked: Bool?
    let engineOn: Bool?
    let acOn: Bool?
    let isDark: Bool
    let resetTrigger: Int
    let onCustomize: () -> Void
    let onReset: () -> Void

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

            switch visual {
            case .default3D:
                CarSceneView(
                    customModelURL: nil,
                    locked: locked,
                    engineOn: engineOn,
                    acOn: acOn,
                    isDark: isDark,
                    resetTrigger: resetTrigger
                )
            case .customUSDZ(let url):
                CarSceneView(
                    customModelURL: url,
                    locked: locked,
                    engineOn: engineOn,
                    acOn: acOn,
                    isDark: isDark,
                    resetTrigger: resetTrigger
                )
            case .turntable(let urls):
                Turntable360View(urls: urls, resetTrigger: resetTrigger)
                    .padding(.horizontal, 14)
            case .singlePhoto(let url, let isCutout):
                SingleCarPhotoView(url: url, isCutout: isCutout, isDark: isDark)
            }
        }
        .contentShape(Rectangle())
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

    @Environment(\.dismiss) private var dismiss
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
                    infoBanner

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

                        Toggle("单张照片自动 AI 抠图去背景（像官方棚拍车图）", isOn: $autoCutout)
                            .font(.system(size: 12.5, weight: .medium))
                            .tint(Theme.accent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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
            let saved = try VehicleVisualStore.savePhotos(images, for: car.vin, autoCutout: autoCutout)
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
        do {
            guard let url = try result.get().first else { return }
            let saved = try VehicleVisualStore.saveUSDZ(from: url, for: car.vin)
            visual = saved
            Haptics.success()
            dismiss()
        } catch {
            errorMessage = "导入 3D 模型失败：\(error.localizedDescription)"
            Haptics.failure()
        }
    }
}
