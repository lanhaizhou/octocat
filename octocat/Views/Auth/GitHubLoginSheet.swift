import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct GitHubLoginSheet: View {
    @Environment(AuthStore.self) private var authStore
    @Environment(\.openURL) private var openURL

    @State private var customClientID = ""
    @State private var isTokenSectionExpanded = false
    @State private var personalAccessToken = ""
    @State private var didCopyUserCode = false

    private var trimmedCustomClientID: String {
        customClientID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headerSection

                    if let notice = authStore.loginNoticeMessage, !notice.isEmpty {
                        noticeBanner(notice)
                    }

                    deviceFlowCard

                    personalTokenCard

                    privacyFooter
                }
                .padding(16)
            }
            .background(Color.octocatProfileCanvas)
            .navigationTitle("登录 GitHub")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        authStore.dismissLoginSheet()
                    }
                    .foregroundStyle(Color.primary)
                }
            }
            .onChange(of: authStore.deviceFlowState) { _, newState in
                switch newState {
                case .idle, .requestingCode:
                    didCopyUserCode = false
                case .awaitingAuthorization, .verifying, .failed:
                    break
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.octocatAccentRed.opacity(0.12))
                .frame(width: 52, height: 52)
                .overlay {
                    Image(systemName: "person.badge.key.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.octocatAccentRed)
                }

            VStack(alignment: .leading, spacing: 4) {
                Text("登录 GitHub 账号")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(Color.primary)
                Text("同步 Star、查看关注动态，并直接管理 Watch 与 Fork。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }

    private func noticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.octocatAccentRed)
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            Color.octocatAccentRed.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    // MARK: - Primary Device Flow Card

    private var deviceFlowCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.octocatAccentRed)
                Text("官方设备码授权（推荐）")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.primary)
                Spacer()
                Text("无需后端")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.octocatProfileCanvas, in: Capsule())
            }

            switch authStore.deviceFlowState {
            case .idle:
                deviceFlowIdleContent
            case .requestingCode:
                statusRow(text: "正在向 GitHub 获取授权码...")
            case .awaitingAuthorization(let authorization):
                deviceFlowAwaitingContent(authorization)
            case .verifying:
                statusRow(text: "授权成功，正在加载账号信息...")
            case .failed(let message):
                deviceFlowFailedContent(message)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.octocatSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    @ViewBuilder
    private var deviceFlowIdleContent: some View {
        if authStore.isDeviceFlowConfigured {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    stepRow(index: "1", text: "获取 8 位一次性验证码并自动复制")
                    stepRow(index: "2", text: "在 GitHub 官方页面粘贴验证码并确认授权")
                }

                Button {
                    startDeviceFlow()
                } label: {
                    Text("使用 GitHub 账号登录")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            Color.octocatAccentRed,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("当前构建尚未配置 GITHUB_OAUTH_CLIENT_ID。你可以在下方临时填入一个已开启 Device Flow 的 OAuth App Client ID，或直接展开下方使用 Personal Access Token 登录。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                TextField("输入 OAuth App Client ID（例如 Ov23...）", text: $customClientID)
                    .font(.system(size: 13.5))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        Color.octocatProfileCanvas,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .onSubmit {
                        if !trimmedCustomClientID.isEmpty {
                            startDeviceFlow(overrideClientID: trimmedCustomClientID)
                        }
                    }

                Button {
                    startDeviceFlow(overrideClientID: trimmedCustomClientID)
                } label: {
                    Text("使用此 Client ID 登录")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(
                            trimmedCustomClientID.isEmpty ? Color.secondary.opacity(0.35) : Color.octocatAccentRed,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(trimmedCustomClientID.isEmpty)

                Button {
                    openURL(GitHubOAuthConfig.newOAuthAppURL)
                } label: {
                    HStack(spacing: 4) {
                        Text("去 GitHub 创建 OAuth App")
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11.5))
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.octocatAccentRed)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func deviceFlowAwaitingContent(_ authorization: GitHubDeviceAuthorization) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                copyUserCode(authorization.userCode)
            } label: {
                VStack(spacing: 6) {
                    Text(authorization.userCode)
                        .font(.system(size: 28, weight: .bold, design: .monospaced))
                        .tracking(2)
                        .foregroundStyle(Color.primary)
                        .textSelection(.enabled)

                    HStack(spacing: 4) {
                        Image(systemName: didCopyUserCode ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text(didCopyUserCode ? "已复制验证码" : "轻点复制验证码")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(didCopyUserCode ? Color.green : .secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    Color.octocatProfileCanvas,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("复制验证码 \(authorization.userCode)")

            Button {
                copyUserCode(authorization.userCode)
                openURL(authorization.verificationURI)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 14, weight: .semibold))
                    Text("复制验证码并前往 GitHub 授权")
                        .font(.system(size: 14.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    Color.octocatAccentRed,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("等待你在 GitHub 完成授权...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text("剩余 \(formattedRemainingTime(until: authorization.expiresAt, now: context.date))")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            Button("取消本次授权") {
                authStore.cancelDeviceFlow()
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .buttonStyle(.plain)
        }
    }

    private func deviceFlowFailedContent(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
                    .padding(.top, 2)
                Text(message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                startDeviceFlow(overrideClientID: trimmedCustomClientID.isEmpty ? nil : trimmedCustomClientID)
            } label: {
                Text("重新获取授权码")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(
                        Color.octocatAccentRed,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private func stepRow(index: String, text: String) -> some View {
        HStack(spacing: 8) {
            Text(index)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.octocatAccentRed)
                .frame(width: 20, height: 20)
                .background(Color.octocatAccentRed.opacity(0.10), in: Circle())

            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    private func statusRow(text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    // MARK: - Secondary Personal Access Token Card

    private var personalTokenCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            DisclosureGroup(isExpanded: $isTokenSectionExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("适用于开发者或自定义权限场景。验证通过后会加密保存在本地 Keychain 中。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)

                    SecureField("粘贴 ghp_... 或 github_pat_...", text: $personalAccessToken)
                        .font(.system(size: 13.5))
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            Color.octocatProfileCanvas,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .onSubmit {
                            submitPersonalAccessToken()
                        }

                    if let error = authStore.tokenLoginError, !error.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                                .padding(.top, 1)
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Button {
                        submitPersonalAccessToken()
                    } label: {
                        HStack(spacing: 8) {
                            if authStore.isSigningInWithToken {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                            Text(authStore.isSigningInWithToken ? "正在验证..." : "验证并登录")
                                .font(.system(size: 14.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(
                            personalAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? Color.secondary.opacity(0.35)
                                : Color.primary,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(
                        authStore.isSigningInWithToken ||
                        personalAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )

                    Button {
                        openURL(GitHubOAuthConfig.newPersonalTokenURL)
                    } label: {
                        HStack(spacing: 4) {
                            Text("前往 GitHub 创建 Token")
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 11.5))
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.octocatAccentRed)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 12)
            } label: {
                Text("使用 Personal Access Token 登录")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.primary)
            }
            .tint(Color.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.octocatSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    // MARK: - Privacy Footer

    private var privacyFooter: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.top, 1)

            Text("Octocat 不会接触或保存你的 GitHub 密码；登录全程在 GitHub 官方页面完成，授权凭据仅加密保存在本机系统 Keychain 中。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Actions

    private func startDeviceFlow(overrideClientID: String? = nil) {
        Task {
            await authStore.startDeviceFlow(overrideClientID: overrideClientID)
        }
    }

    private func submitPersonalAccessToken() {
        let token = personalAccessToken
        Task {
            let success = await authStore.signInWithPersonalAccessToken(token)
            if success {
                personalAccessToken = ""
            }
        }
    }

    private func copyUserCode(_ code: String) {
        copyToPasteboard(code)
        withAnimation(.easeInOut(duration: 0.15)) {
            didCopyUserCode = true
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeInOut(duration: 0.15)) {
                didCopyUserCode = false
            }
        }
    }

    private func formattedRemainingTime(until expiresAt: Date, now: Date) -> String {
        let remaining = max(0, Int(ceil(expiresAt.timeIntervalSince(now))))
        let minutes = remaining / 60
        let seconds = remaining % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func copyToPasteboard(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
