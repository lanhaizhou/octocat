import PhotosUI
import SwiftUI

struct ProfileCoverBackdrop: View {
    let coverStore: ProfileCoverStore

    var body: some View {
        ZStack {
            if let cgImage = coverStore.customCoverImage {
                GeometryReader { proxy in
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
            } else {
                presetBackground(coverStore.selectedPreset)
            }

            if coverStore.customCoverImage != nil {
                // Gentle legibility scrim over custom photos
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.20), location: 0.0),
                        .init(color: .black.opacity(0.12), location: 0.48),
                        .init(color: .black.opacity(0.32), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                // Feather-soft veil so matte presets stay airy
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.08), location: 0.0),
                        .init(color: .clear, location: 0.45),
                        .init(color: .black.opacity(0.14), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .clipped()
    }

    private func presetBackground(_ preset: ProfileCoverPreset) -> some View {
        ZStack {
            LinearGradient(
                colors: preset.gradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    preset.glowColor.opacity(0.30),
                    .clear
                ],
                center: .init(x: 0.78, y: 0.22),
                startRadius: 20,
                endRadius: 340
            )

            RadialGradient(
                colors: [
                    preset.glowColor.opacity(0.18),
                    .clear
                ],
                center: .init(x: 0.15, y: 0.75),
                startRadius: 10,
                endRadius: 260
            )
        }
    }
}

struct ProfileCoverPickerSheet: View {
    let coverStore: ProfileCoverStore

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isProcessingPhoto = false
    @State private var photoErrorMessage: String?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Live preview card
                    ZStack(alignment: .bottomLeading) {
                        ProfileCoverBackdrop(coverStore: coverStore)
                            .frame(height: 150)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                        Text(coverStore.hasCustomImage ? "自定义照片" : coverStore.selectedPreset.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.32), in: Capsule())
                            .padding(12)
                    }
                    .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 3)

                    // Photo library picker
                    VStack(alignment: .leading, spacing: 8) {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            HStack(spacing: 8) {
                                if isProcessingPhoto {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: "photo.on.rectangle.angled")
                                }
                                Text(isProcessingPhoto ? "正在处理图片…" : "从相册选择照片")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.octocatAccentRed)
                        .controlSize(.large)
                        .disabled(isProcessingPhoto)

                        if let photoErrorMessage {
                            Text(photoErrorMessage)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    // Built-in preset gallery
                    VStack(alignment: .leading, spacing: 12) {
                        Text("精选氛围封面")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(ProfileCoverPreset.allCases) { preset in
                                let isSelected = !coverStore.hasCustomImage && coverStore.selectedPreset == preset
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        coverStore.selectPreset(preset)
                                    }
                                    photoErrorMessage = nil
                                } label: {
                                    presetSwatch(preset: preset, isSelected: isSelected)
                                }
                                .buttonStyle(.plain)
                                .disabled(isProcessingPhoto)
                            }
                        }
                    }

                    if coverStore.hasCustomImage {
                        Button("恢复默认封面", role: .destructive) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                coverStore.resetToDefault()
                            }
                            photoErrorMessage = nil
                        }
                        .buttonStyle(.bordered)
                        .disabled(isProcessingPhoto)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(16)
            }
            .background(Color.octocatBackground.ignoresSafeArea())
            .navigationTitle("自定义封面")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .task(id: selectedPhotoItem) {
                guard let selectedPhotoItem else { return }
                await loadSelectedPhoto(selectedPhotoItem)
            }
        }
    }

    private func presetSwatch(preset: ProfileCoverPreset, isSelected: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                LinearGradient(
                    colors: preset.gradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [preset.glowColor.opacity(0.42), .clear],
                    center: .init(x: 0.8, y: 0.2),
                    startRadius: 5,
                    endRadius: 120
                )
            }
            .frame(height: 76)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
            }

            HStack {
                Text(preset.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .shadow(color: .black.opacity(0.08), radius: 4, x: 0, y: 2)
    }

    private func loadSelectedPhoto(_ item: PhotosPickerItem) async {
        isProcessingPhoto = true
        photoErrorMessage = nil
        defer {
            isProcessingPhoto = false
            selectedPhotoItem = nil
        }

        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  !Task.isCancelled,
                  coverStore.setCustomImageData(data)
            else {
                photoErrorMessage = "无法读取所选图片，请换一张重试。"
                return
            }
            dismiss()
        } catch {
            photoErrorMessage = "无法读取所选图片，请换一张重试。"
        }
    }
}
