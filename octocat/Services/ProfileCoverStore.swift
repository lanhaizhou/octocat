import Foundation
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum ProfileCoverPreset: String, CaseIterable, Identifiable, Sendable {
    case forestMist
    case midnightOcean
    case duskPlum
    case obsidianEmber
    case auroraPine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .forestMist:
            return "深林雾色"
        case .midnightOcean:
            return "午夜深海"
        case .duskPlum:
            return "暮色紫烟"
        case .obsidianEmber:
            return "暗夜微光"
        case .auroraPine:
            return "极光松影"
        }
    }

    var gradientColors: [Color] {
        switch self {
        case .forestMist:
            return [
                Color(red: 0.19, green: 0.30, blue: 0.31),
                Color(red: 0.24, green: 0.36, blue: 0.37),
                Color(red: 0.21, green: 0.31, blue: 0.33)
            ]
        case .midnightOcean:
            return [
                Color(red: 0.16, green: 0.25, blue: 0.38),
                Color(red: 0.21, green: 0.32, blue: 0.46),
                Color(red: 0.18, green: 0.27, blue: 0.39)
            ]
        case .duskPlum:
            return [
                Color(red: 0.31, green: 0.23, blue: 0.35),
                Color(red: 0.37, green: 0.28, blue: 0.40),
                Color(red: 0.28, green: 0.21, blue: 0.32)
            ]
        case .obsidianEmber:
            return [
                Color(red: 0.28, green: 0.24, blue: 0.23),
                Color(red: 0.35, green: 0.28, blue: 0.25),
                Color(red: 0.25, green: 0.22, blue: 0.22)
            ]
        case .auroraPine:
            return [
                Color(red: 0.16, green: 0.30, blue: 0.28),
                Color(red: 0.21, green: 0.38, blue: 0.34),
                Color(red: 0.17, green: 0.31, blue: 0.29)
            ]
        }
    }

    var glowColor: Color {
        switch self {
        case .forestMist:
            return Color(red: 0.44, green: 0.62, blue: 0.60)
        case .midnightOcean:
            return Color(red: 0.38, green: 0.58, blue: 0.80)
        case .duskPlum:
            return Color(red: 0.68, green: 0.48, blue: 0.64)
        case .obsidianEmber:
            return Color(red: 0.76, green: 0.50, blue: 0.40)
        case .auroraPine:
            return Color(red: 0.34, green: 0.68, blue: 0.58)
        }
    }

    static func preset(for login: String) -> ProfileCoverPreset {
        let hash = login.lowercased().utf8.reduce(UInt64(5381)) { ($0 &<< 5) &+ $0 &+ UInt64($1) }
        let presets = Self.allCases
        return presets[Int(hash % UInt64(presets.count))]
    }
}

@Observable
final class ProfileCoverStore {
    private static let presetKey = "octocat.profile.cover.preset.v1"
    private static let coverFileName = "octocat_profile_cover.jpg"

    private(set) var selectedPreset: ProfileCoverPreset = .forestMist
    private(set) var customCoverImage: CGImage?

    var hasCustomImage: Bool {
        customCoverImage != nil
    }

    init() {
        loadFromDisk()
    }

    func selectPreset(_ preset: ProfileCoverPreset) {
        selectedPreset = preset
        UserDefaults.standard.set(preset.rawValue, forKey: Self.presetKey)
        customCoverImage = nil
        if let url = coverFileURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    @discardableResult
    func setCustomImageData(_ data: Data) -> Bool {
        guard let cgImage = Self.decodeThumbnail(from: data, maxPixelSize: 1600),
              let jpegData = Self.encodeJPEG(from: cgImage, quality: 0.85),
              let url = coverFileURL
        else {
            return false
        }

        do {
            try jpegData.write(to: url, options: .atomic)
            customCoverImage = cgImage
            return true
        } catch {
            return false
        }
    }

    func resetToDefault() {
        selectPreset(.forestMist)
    }

    private var coverFileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent(Self.coverFileName)
    }

    private func loadFromDisk() {
        if let rawPreset = UserDefaults.standard.string(forKey: Self.presetKey),
           let preset = ProfileCoverPreset(rawValue: rawPreset) {
            selectedPreset = preset
        }

        if let url = coverFileURL,
           let data = try? Data(contentsOf: url),
           let cgImage = Self.decodeThumbnail(from: data, maxPixelSize: 1600) {
            customCoverImage = cgImage
        }
    }

    private static func decodeThumbnail(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func encodeJPEG(from image: CGImage, quality: CGFloat) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return output as Data
    }
}
