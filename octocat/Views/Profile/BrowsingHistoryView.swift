import SwiftUI

struct BrowsingHistoryView: View {
    @Environment(BrowsingHistoryStore.self) private var historyStore
    @State private var isShowingClearAlert = false

    var body: some View {
        Group {
            if historyStore.entries.isEmpty {
                ContentUnavailableView {
                    Label("暂无浏览记录", systemImage: "clock")
                } description: {
                    Text("点开看过的仓库会自动保存在这里")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    RepositoryGrid(repositories: historyStore.repositories)
                        .padding(.bottom, 20)
                }
            }
        }
        .background(Color.octocatProfileCanvas.ignoresSafeArea())
        .navigationTitle("浏览记录")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        #endif
        .toolbar {
            if !historyStore.entries.isEmpty {
                #if os(iOS)
                ToolbarItem(placement: .topBarTrailing) {
                    clearButton
                }
                #else
                ToolbarItem(placement: .automatic) {
                    clearButton
                }
                #endif
            }
        }
        .alert("清空浏览记录", isPresented: $isShowingClearAlert) {
            Button("清空", role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    historyStore.clear()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后无法恢复，不影响已保存的 Star。")
        }
    }

    private var clearButton: some View {
        Button("清空") {
            isShowingClearAlert = true
        }
        .foregroundStyle(.primary)
    }
}
