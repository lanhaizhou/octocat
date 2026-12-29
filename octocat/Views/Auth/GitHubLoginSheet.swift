import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 关注、Star、Watch、Fork 和切换账号从当前位置打开同一套登录界面。
struct GitHubLoginSheet: View {
    @Environment(AuthStore.self) private var authStore

    var body: some View {
        NavigationStack {
            GitHubLoginView()
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", systemImage: "xmark", action: authStore.dismissLoginSheet)
                            .labelStyle(.iconOnly)
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 620)
        #endif
    }
}

struct GitHubLoginView: View {
    @Environment(AuthStore.self) private var authStore
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isEditing: Bool

    @State private var prefersToken: Bool?
    @State private var personalAccessToken = ""
    @State private var customClientID = ""
    @State private var didCopyUserCode = false
    @State private var showMissingCredential = false

    // 没有内置 Client ID 时，用户可以直接粘贴令牌，无需先注册 OAuth App。
    private var usesToken: Bool {
        prefersToken ?? !authStore.isDeviceFlowConfigured
    }

    private var requiresClientID: Bool {
        !usesToken && !authStore.isDeviceFlowConfigured
    }

    private var isAuthorizing: Bool {
        switch authStore.deviceFlowState {
        case .idle, .failed: false
        case .requestingCode, .awaitingAuthorization, .verifying: true
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = isEditing || isAuthorizing || dynamicTypeSize.isAccessibilitySize || proxy.size.height < 560
            ScrollView {
                loginContent(compact: compact)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: compact)
            }
            .scrollBounceBehavior(.basedOnSize)
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
        }
        .background(.background)
        .onChange(of: authStore.deviceFlowState) { _, _ in
            didCopyUserCode = false
        }
    }

    private func loginContent(compact: Bool) -> some View {
        VStack(spacing: 0) {
            LoginIllustration(compact: compact)

            VStack(spacing: 10) {
                Text(title)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.primary.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)

            VStack(spacing: 24) {
                loginControls
                if !isAuthorizing {
                    Label("登录凭据仅保存在本机钥匙串", systemImage: "lock")
                        .font(.footnote)
                        .foregroundStyle(.primary.opacity(0.68))
                }
            }
            .padding(.top, compact ? 16 : (usesToken || requiresClientID ? 22 : 36))
            .frame(maxWidth: 360)
            .padding(.horizontal, 28)
        }
    }

    private var title: String {
        if isAuthorizing { return "GitHub 授权" }
        return authStore.isAuthenticated ? "登录其他账号" : "Octocat"
    }

    private var subtitle: String {
        switch authStore.deviceFlowState {
        case .requestingCode:
            return "正在向 GitHub 获取验证码…"
        case .awaitingAuthorization:
            return "在 GitHub 粘贴下方验证码，确认授权后返回这里。"
        case .verifying:
            return "授权成功，正在加载账号信息…"
        case .idle, .failed:
            return authStore.loginNoticeMessage ?? "同步 GitHub Star，查看仓库和关注动态"
        }
    }

    @ViewBuilder
    private var loginControls: some View {
        switch authStore.deviceFlowState {
        case .requestingCode, .verifying:
            VStack(spacing: 16) {
                ProgressView().accessibilityLabel(Text(subtitle))
                cancelButton
            }
        case .awaitingAuthorization(let authorization):
            authorizationControls(authorization)
        case .idle, .failed:
            VStack(spacing: 12) {
                if usesToken || requiresClientID {
                    credentialField
                }
                if let message = loginError {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.primary, Color.octocatAccentRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button(action: submit) {
                    HStack(spacing: 8) {
                        if authStore.isSigningInWithToken {
                            ProgressView().controlSize(.small)
                        }
                        Text(submitTitle)
                    }
                }
                .buttonStyle(LoginButtonStyle())
                .disabled(authStore.isSigningInWithToken)

                Button(usesToken ? "使用设备码登录" : "使用个人访问令牌登录") {
                    isEditing = false
                    clearErrors()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        prefersToken = !usesToken
                    }
                }
                .buttonStyle(LoginLinkStyle())
                .disabled(authStore.isSigningInWithToken)
            }
        }
    }

    // MARK: - Sign in

    private var credentialField: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    fieldTitle
                    Spacer()
                    createCredentialLink
                }
                VStack(alignment: .leading, spacing: 0) {
                    fieldTitle
                    createCredentialLink
                }
            }

            HStack(spacing: 10) {
                Image(systemName: usesToken ? "key" : "app.dashed")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Group {
                    if usesToken {
                        SecureField("粘贴 GitHub Token", text: $personalAccessToken)
                    } else {
                        TextField("输入 OAuth App Client ID", text: $customClientID)
                    }
                }
                .focused($isEditing)
                .textFieldStyle(.plain)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(submit)
                .disabled(authStore.isSigningInWithToken)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 52)
            .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15)
                    .strokeBorder(.primary.opacity(isEditing ? 0.7 : 0.1), lineWidth: isEditing ? 1.5 : 1)
            }
            .onChange(of: personalAccessToken) { _, _ in clearErrors() }
            .onChange(of: customClientID) { _, _ in clearErrors() }

            if requiresClientID {
                Text("请使用已开启 Device Flow 的 OAuth App。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }

    private var fieldTitle: some View {
        Text(usesToken ? "个人访问令牌" : "Client ID")
            .font(.subheadline.weight(.semibold))
    }

    private var createCredentialLink: some View {
        Link(destination: usesToken ? GitHubOAuthConfig.newPersonalTokenURL : GitHubOAuthConfig.newOAuthAppURL) {
            HStack(spacing: 3) {
                Text(usesToken ? "创建令牌" : "创建 OAuth App")
                Image(systemName: "arrow.up.right")
                    .imageScale(.small)
            }
            .font(.subheadline)
            .foregroundStyle(.primary.opacity(0.75))
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    private var loginError: String? {
        if showMissingCredential {
            return usesToken ? "请粘贴 GitHub 个人访问令牌。" : "请输入 OAuth App 的 Client ID。"
        }
        if usesToken { return authStore.tokenLoginError }
        if case .failed(let message) = authStore.deviceFlowState { return message }
        return nil
    }

    private func clearErrors() {
        showMissingCredential = false
        authStore.clearLoginErrors()
    }

    private var submitTitle: String {
        if authStore.isSigningInWithToken { return "正在验证…" }
        if !usesToken, case .failed = authStore.deviceFlowState { return "重新获取验证码" }
        return requiresClientID ? "获取验证码" : "登录 GitHub"
    }

    private func submit() {
        guard !authStore.isSigningInWithToken, !isAuthorizing else { return }
        let credential = usesToken ? personalAccessToken : customClientID
        if (usesToken || requiresClientID), credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showMissingCredential = true
            isEditing = true
            return
        }
        isEditing = false
        if usesToken {
            Task {
                if await authStore.signInWithPersonalAccessToken(credential) {
                    personalAccessToken = ""
                }
            }
        } else {
            Task {
                await authStore.startDeviceFlow(overrideClientID: credential)
            }
        }
    }

    // MARK: - Device authorization

    private func authorizationControls(_ authorization: GitHubDeviceAuthorization) -> some View {
        VStack(spacing: 16) {
            Button {
                copyUserCode(authorization.userCode)
            } label: {
                VStack(spacing: 8) {
                    Text(authorization.userCode)
                        .font(.system(.largeTitle, design: .monospaced, weight: .bold))
                        .tracking(2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.45)
                    Label(didCopyUserCode ? "已复制" : "复制验证码",
                          systemImage: didCopyUserCode ? "checkmark" : "doc.on.doc")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 16))
            }
            .buttonStyle(.plain)

            Button {
                copyUserCode(authorization.userCode)
                openURL(authorization.verificationURI)
            } label: {
                HStack(spacing: 6) {
                    Text("复制并前往 GitHub")
                    Image(systemName: "arrow.up.right")
                }
            }
            .buttonStyle(LoginButtonStyle())

            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = max(0, Int(ceil(authorization.expiresAt.timeIntervalSince(context.date))))
                let countdown = String(format: "%02d:%02d", remaining / 60, remaining % 60)
                Text("等待授权 · 剩余 \(countdown)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            cancelButton
        }
    }

    private var cancelButton: some View {
        Button("取消授权", action: authStore.cancelDeviceFlow)
            .buttonStyle(LoginLinkStyle())
    }

    private func copyUserCode(_ code: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = code
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        #endif
        didCopyUserCode = true
    }
}

private struct LoginButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.background)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color.primary, in: Capsule())
            .opacity(isEnabled && !configuration.isPressed ? 1 : 0.75)
    }
}

private struct LoginLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

#Preview("令牌登录") {
    GitHubLoginView()
        .environment(AuthStore(
            storage: InMemoryCredentialStorage(),
            clientIDProvider: { nil }
        ))
}

#Preview("设备码登录") {
    GitHubLoginView()
        .environment(AuthStore(
            storage: InMemoryCredentialStorage(),
            clientIDProvider: { "preview" }
        ))
        .preferredColorScheme(.dark)
}
