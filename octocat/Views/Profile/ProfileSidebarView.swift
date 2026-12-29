import SwiftUI

struct ProfileSidebarView: View {
    let user: GitHubUser?
    let fallbackLogin: String?
    let isAuthenticated: Bool
    let browsingHistoryCount: Int
    let activeModelName: String?
    let cacheSizeText: String
    let didClearCache: Bool
    let onOpenHistory: () -> Void
    let onOpenAISettings: () -> Void
    let onClearCache: () -> Void
    let onSwitchAccount: () -> Void
    let onSignOut: () -> Void

    @Environment(AppearanceStore.self) private var appearanceStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resolvedModelLabel: String {
        let trimmed = (activeModelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未配置" : trimmed
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    identityHeader
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 16)

                    VStack(spacing: 12) {
                        featuresCard
                        preferencesCard
                    }
                    .padding(.horizontal, 16)

                    Spacer(minLength: 24)

                    if isAuthenticated {
                        accountCard
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                    }
                }
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            Color.octocatBackground
                .ignoresSafeArea(edges: .vertical)
                .shadow(color: .black.opacity(0.12), radius: 20, x: 4, y: 0)
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 0.5)
                .ignoresSafeArea(edges: .vertical)
        }
        .accessibilityAddTraits(.isModal)
    }

    // MARK: - Sections

    @ViewBuilder
    private var identityHeader: some View {
        if isAuthenticated {
            HStack(spacing: 12) {
                avatarView

                VStack(alignment: .leading, spacing: 2) {
                    if let user {
                        let trimmedName = (user.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedName.isEmpty && trimmedName.caseInsensitiveCompare(user.login) != .orderedSame {
                            Text(trimmedName)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("@\(user.login)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text("@\(user.login)")
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("GitHub 账号")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else if let login = fallbackLogin {
                        Text("@\(login)")
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("GitHub 账号")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("GitHub 账号")
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("设置")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("未登录 GitHub")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var avatarView: some View {
        let monogram = String((user?.login ?? fallbackLogin ?? "O").prefix(1)).uppercased()
        return AsyncImage(url: user?.avatarURL) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                Circle()
                    .fill(Color.primary.opacity(0.08))
                    .overlay {
                        Text(monogram)
                            .font(.headline)
                            .foregroundStyle(.primary)
                    }
            }
        }
        .frame(width: 42, height: 42)
        .clipShape(Circle())
        .overlay {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
    }

    private var featuresCard: some View {
        SidebarCard {
            SidebarActionRow(
                systemImage: "clock.arrow.circlepath",
                title: "浏览记录",
                detail: browsingHistoryCount > 0 ? browsingHistoryCount.formatted() : nil,
                showsChevron: true,
                action: onOpenHistory
            )

            sidebarInsetDivider

            SidebarActionRow(
                systemImage: "sparkles",
                title: "AI 模型设置",
                detail: resolvedModelLabel,
                showsChevron: true,
                action: onOpenAISettings
            )
        }
    }

    private var preferencesCard: some View {
        SidebarCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.body)
                        .imageScale(.medium)
                        .foregroundStyle(.primary)
                        .frame(width: 24, alignment: .center)

                    Text("外观模式")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 0)
                }

                Picker("外观模式", selection: Binding(
                    get: { appearanceStore.appearance },
                    set: { newValue in
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                            appearanceStore.appearance = newValue
                        }
                    }
                )) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)

            sidebarInsetDivider

            SidebarActionRow(
                systemImage: "xmark.bin",
                title: "清除缓存",
                detail: didClearCache ? "已清理" : (cacheSizeText.isEmpty ? nil : cacheSizeText),
                detailColor: didClearCache ? .green : .secondary,
                detailIcon: didClearCache ? "checkmark" : nil,
                showsChevron: false,
                action: onClearCache
            )
        }
    }

    private var accountCard: some View {
        SidebarCard {
            SidebarActionRow(
                systemImage: "person.2",
                title: "切换账号",
                showsChevron: true,
                action: onSwitchAccount
            )

            sidebarInsetDivider

            SidebarActionRow(
                systemImage: "rectangle.portrait.and.arrow.right",
                title: "退出登录",
                showsChevron: false,
                tint: Color.octocatAccentRed,
                action: onSignOut
            )
        }
    }

    private var sidebarInsetDivider: some View {
        Divider()
            .padding(.leading, 50)
    }
}

// MARK: - Supporting Components

private struct SidebarCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .background(Color.octocatSurface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct SidebarRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.06 : 0))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct SidebarActionRow: View {
    let systemImage: String
    let title: String
    var detail: String? = nil
    var detailColor: Color = .secondary
    var detailIcon: String? = nil
    var showsChevron: Bool = false
    var tint: Color = .primary
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.body)
                    .imageScale(.medium)
                    .foregroundStyle(tint)
                    .frame(width: 24, alignment: .center)

                if dynamicTypeSize.isAccessibilitySize, let detail {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(tint)
                        detailView(detail)
                    }
                    Spacer(minLength: 8)
                } else {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                        .layoutPriority(1)

                    Spacer(minLength: 10)

                    if let detail {
                        detailView(detail)
                    }
                }

                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowButtonStyle())
    }

    private func detailView(_ text: String) -> some View {
        HStack(spacing: 4) {
            if let detailIcon {
                Image(systemName: detailIcon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(detailColor)
            }
            Text(text)
                .font(.footnote.monospacedDigit())
                .fontWeight(detailColor == .green ? .medium : .regular)
                .foregroundStyle(detailColor)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

// MARK: - Previews

private let previewUser = GitHubUser(
    id: 1,
    login: "lanhaizhou",
    name: "Lanhaizhou",
    avatarUrl: "https://avatars.githubusercontent.com/u/1?v=4",
    htmlUrl: "https://github.com/lanhaizhou",
    bio: nil,
    company: nil,
    location: nil,
    blog: nil,
    publicRepos: 12,
    followers: 34,
    following: 56,
    type: "User",
    createdAt: nil
)

#Preview("Authenticated Light") {
    ProfileSidebarView(
        user: previewUser,
        fallbackLogin: "lanhaizhou",
        isAuthenticated: true,
        browsingHistoryCount: 6,
        activeModelName: "qwen-plus",
        cacheSizeText: "5.3 MB",
        didClearCache: false,
        onOpenHistory: {},
        onOpenAISettings: {},
        onClearCache: {},
        onSwitchAccount: {},
        onSignOut: {}
    )
    .frame(width: 296)
    .environment(AppearanceStore())
    .preferredColorScheme(.light)
}

#Preview("Authenticated Dark") {
    ProfileSidebarView(
        user: previewUser,
        fallbackLogin: "lanhaizhou",
        isAuthenticated: true,
        browsingHistoryCount: 6,
        activeModelName: "qwen-plus",
        cacheSizeText: "5.3 MB",
        didClearCache: false,
        onOpenHistory: {},
        onOpenAISettings: {},
        onClearCache: {},
        onSwitchAccount: {},
        onSignOut: {}
    )
    .frame(width: 296)
    .environment(AppearanceStore())
    .preferredColorScheme(.dark)
}

#Preview("Unauthenticated") {
    ProfileSidebarView(
        user: nil,
        fallbackLogin: nil,
        isAuthenticated: false,
        browsingHistoryCount: 0,
        activeModelName: nil,
        cacheSizeText: "0 KB",
        didClearCache: false,
        onOpenHistory: {},
        onOpenAISettings: {},
        onClearCache: {},
        onSwitchAccount: {},
        onSignOut: {}
    )
    .frame(width: 296)
    .environment(AppearanceStore())
}
