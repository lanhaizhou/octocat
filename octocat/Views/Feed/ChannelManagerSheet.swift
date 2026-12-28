import SwiftUI
import UniformTypeIdentifiers

struct ChannelManagerSheet: View {
    let channelStore: FeedChannelStore
    let selectedCategory: FeedCategory
    let isDiscoverActive: Bool
    let onSelect: (FeedCategory) -> Void
    let onRemove: (FeedCategory) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draggingCategory: FeedCategory?
    @State private var customTitle = ""
    @State private var customKind: FeedChannelKind = .keyword
    @State private var customErrorMessage: String?

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    myChannelsSection

                    if !channelStore.availablePresetChannels.isEmpty {
                        moreChannelsSection
                    }

                    customChannelSection
                }
                .padding(16)
                .onDrop(of: [.text], isTargeted: nil) { _ in
                    draggingCategory = nil
                    return false
                }
            }
            .background(Color.octocatSurface)
            .navigationTitle("全部频道")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.primary)
                }
            }
            .onDisappear {
                draggingCategory = nil
            }
            .onChange(of: customTitle) { _, _ in
                if customErrorMessage != nil {
                    customErrorMessage = nil
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 500)
        #endif
    }

    // MARK: - My Channels

    private var myChannelsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("我的频道")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.primary)

            if channelStore.channels.isEmpty {
                Text("暂无频道")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(Color.octocatProfileCanvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(channelStore.channels) { category in
                        myChannelItem(category)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func myChannelItem(_ category: FeedCategory) -> some View {
        let isSelected = isDiscoverActive && selectedCategory == category
        let isDragging = draggingCategory?.id == category.id

        return ZStack(alignment: .topTrailing) {
            Button {
                onSelect(category)
                dismiss()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: category.systemImage)
                        .font(.system(size: 11.5, weight: .medium))
                    Text(category.title)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
                .background(
                    isSelected ? Color.primary.opacity(0.10) : Color.octocatProfileCanvas,
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    channelStore.remove(category)
                    onRemove(category)
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .background(Color.octocatSurface, in: Circle())
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .accessibilityLabel("移除 \(category.title)")
        }
        .opacity(isDragging ? 0.4 : 1)
        .onDrag {
            draggingCategory = category
            return NSItemProvider(object: category.id as NSString)
        }
        .onDrop(
            of: [.text],
            delegate: ChannelReorderDropDelegate(
                channelStore: channelStore,
                target: category,
                draggingCategory: $draggingCategory
            )
        )
    }

    // MARK: - More Preset Channels

    private var moreChannelsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("更多频道")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.primary)

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(channelStore.availablePresetChannels) { preset in
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            channelStore.add(preset)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(preset.title)
                                .font(.system(size: 13.5, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        }
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 10)
                        .background(Color.octocatProfileCanvas, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("添加 \(preset.title)")
                }
            }
        }
    }

    // MARK: - Custom Channel

    private var customChannelSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("自定义频道")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.primary)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    kindPill(title: "关键词", kind: .keyword)
                    kindPill(title: "编程语言", kind: .language)
                }

                HStack(spacing: 8) {
                    TextField(
                        customKind == .language ? "例如：Ruby、Elixir" : "例如：Agent、MCP、数据库",
                        text: $customTitle
                    )
                    .font(.system(size: 14))
                    .submitLabel(.done)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit {
                        submitCustomChannel()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.octocatSurface, in: Capsule())

                    Button {
                        submitCustomChannel()
                    } label: {
                        Text("添加")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                isCustomInputEmpty ? Color.gray.opacity(0.45) : Color.octocatAccentRed,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isCustomInputEmpty)
                }

                if let customErrorMessage {
                    Text(customErrorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.octocatAccentRed)
                        .padding(.leading, 4)
                }
            }
            .padding(12)
            .background(Color.octocatProfileCanvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func kindPill(title: String, kind: FeedChannelKind) -> some View {
        let isSelected = customKind == kind
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                customKind = kind
            }
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.primary : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    isSelected ? Color.octocatSurface : Color.clear,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private var isCustomInputEmpty: Bool {
        customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submitCustomChannel() {
        let result = channelStore.addCustom(title: customTitle, kind: customKind)
        switch result {
        case .added:
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                customTitle = ""
                customErrorMessage = nil
            }
        case .reservedRecommended:
            customErrorMessage = "「推荐」默认固定在首位，无需添加"
        case .duplicate:
            customErrorMessage = "该频道已在列表中"
        case .tooLong:
            customErrorMessage = "频道名称不超过 \(FeedChannelStore.maxCustomTitleLength) 个字符"
        case .empty:
            customErrorMessage = "请输入频道名称"
        }
    }
}

private struct ChannelReorderDropDelegate: DropDelegate {
    let channelStore: FeedChannelStore
    let target: FeedCategory
    @Binding var draggingCategory: FeedCategory?

    func dropEntered(info: DropInfo) {
        guard let dragging = draggingCategory,
              dragging.id != target.id,
              let fromIndex = channelStore.channels.firstIndex(where: { $0.id == dragging.id }),
              let toIndex = channelStore.channels.firstIndex(where: { $0.id == target.id })
        else { return }

        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            channelStore.move(from: fromIndex, to: toIndex)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingCategory = nil
        return true
    }
}
