import Observation
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@Observable
final class AppearanceStore {
    private static let storageKey = "octocat.app.appearance.v1"

    var appearance: AppAppearance {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: Self.storageKey)
        }
    }

    init() {
        if let rawValue = UserDefaults.standard.string(forKey: Self.storageKey),
           let saved = AppAppearance(rawValue: rawValue) {
            self.appearance = saved
        } else {
            self.appearance = .system
        }
    }
}
