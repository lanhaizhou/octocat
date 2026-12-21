import SwiftUI

struct LanguageTheme: Sendable {
    let primary: Color
    let secondary: Color
    let badgeColor: Color

    static func theme(for language: String?) -> LanguageTheme {
        let key = (language ?? "").lowercased()
        switch key {
        case "swift":
            return LanguageTheme(
                primary: Color(red: 0.96, green: 0.36, blue: 0.24),
                secondary: Color(red: 0.99, green: 0.56, blue: 0.32),
                badgeColor: Color(red: 0.94, green: 0.32, blue: 0.22)
            )
        case "python":
            return LanguageTheme(
                primary: Color(red: 0.21, green: 0.45, blue: 0.68),
                secondary: Color(red: 0.30, green: 0.60, blue: 0.78),
                badgeColor: Color(red: 0.21, green: 0.45, blue: 0.68)
            )
        case "typescript":
            return LanguageTheme(
                primary: Color(red: 0.18, green: 0.47, blue: 0.78),
                secondary: Color(red: 0.29, green: 0.62, blue: 0.89),
                badgeColor: Color(red: 0.19, green: 0.47, blue: 0.78)
            )
        case "javascript":
            return LanguageTheme(
                primary: Color(red: 0.88, green: 0.67, blue: 0.12),
                secondary: Color(red: 0.95, green: 0.79, blue: 0.26),
                badgeColor: Color(red: 0.86, green: 0.65, blue: 0.10)
            )
        case "rust":
            return LanguageTheme(
                primary: Color(red: 0.72, green: 0.34, blue: 0.22),
                secondary: Color(red: 0.85, green: 0.48, blue: 0.33),
                badgeColor: Color(red: 0.74, green: 0.35, blue: 0.22)
            )
        case "go":
            return LanguageTheme(
                primary: Color(red: 0.00, green: 0.63, blue: 0.78),
                secondary: Color(red: 0.16, green: 0.75, blue: 0.86),
                badgeColor: Color(red: 0.00, green: 0.63, blue: 0.78)
            )
        case "c++", "c":
            return LanguageTheme(
                primary: Color(red: 0.86, green: 0.24, blue: 0.47),
                secondary: Color(red: 0.93, green: 0.42, blue: 0.60),
                badgeColor: Color(red: 0.86, green: 0.24, blue: 0.47)
            )
        case "java", "kotlin":
            return LanguageTheme(
                primary: Color(red: 0.50, green: 0.33, blue: 0.84),
                secondary: Color(red: 0.65, green: 0.46, blue: 0.92),
                badgeColor: Color(red: 0.50, green: 0.33, blue: 0.84)
            )
        case "vue":
            return LanguageTheme(
                primary: Color(red: 0.20, green: 0.66, blue: 0.46),
                secondary: Color(red: 0.31, green: 0.78, blue: 0.58),
                badgeColor: Color(red: 0.20, green: 0.66, blue: 0.46)
            )
        case "shell":
            return LanguageTheme(
                primary: Color(red: 0.25, green: 0.56, blue: 0.36),
                secondary: Color(red: 0.37, green: 0.69, blue: 0.48),
                badgeColor: Color(red: 0.25, green: 0.56, blue: 0.36)
            )
        default:
            return LanguageTheme(
                primary: Color(red: 0.26, green: 0.31, blue: 0.42),
                secondary: Color(red: 0.40, green: 0.46, blue: 0.58),
                badgeColor: Color(red: 0.38, green: 0.43, blue: 0.52)
            )
        }
    }
}

extension Color {
    #if os(macOS)
    static let octocatBackground = Color(nsColor: .windowBackgroundColor)
    static let octocatSurface = Color(nsColor: .controlBackgroundColor)
    static let octocatProfileCanvas = Color(nsColor: .windowBackgroundColor)
    #else
    static let octocatBackground = Color(uiColor: .systemGroupedBackground)
    static let octocatSurface = Color(uiColor: .secondarySystemGroupedBackground)
    static let octocatProfileCanvas = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .systemGroupedBackground
            : UIColor(red: 0.97, green: 0.97, blue: 0.975, alpha: 1.0)
    })
    #endif

    /// 小红书活力红点缀色
    static let octocatAccentRed = Color(red: 1.0, green: 0.14, blue: 0.26)
}
