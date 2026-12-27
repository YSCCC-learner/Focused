#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class IOSRootViewModel: ObservableObject {
    @Published var selectedTab: Int = 0
    @Published var showFolderPicker: Bool = false
    @Published var showSyncSheet: Bool = false
}

struct IOSRootView: View {
    @StateObject private var viewModel = IOSRootViewModel()
    @ObservedObject private var cloudStore = ICloudJSONStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $viewModel.selectedTab) {
            NavigationStack {
                TodoListView()
                    .padding(.top, 8)
                    .navigationTitle("待办清单")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            syncButton
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            refreshButton
                        }
                    }
            }
            .tabItem {
                Label("待办", systemImage: "checklist")
            }
            .tag(0)

            NavigationStack {
                AppleRemindersView()
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .navigationTitle("提醒事项")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            syncButton
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            refreshButton
                        }
                    }
            }
            .tabItem {
                Label("提醒", systemImage: "bell")
            }
            .tag(1)

            NavigationStack {
                RoutineCountdownView(showsMacWindowBar: false)
                    .navigationTitle("周期倒计时")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            syncButton
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            refreshButton
                        }
                    }
            }
            .tabItem {
                Label("倒计时", systemImage: "timer")
            }
            .tag(2)

            NavigationStack {
                ExpenseView(showsMacWindowBar: false)
                    .navigationTitle("支出统计")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            syncButton
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            refreshButton
                        }
                    }
            }
            .tabItem {
                Label("支出", systemImage: "yensign.circle")
            }
            .tag(3)
        }
        .sheet(isPresented: $viewModel.showSyncSheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: cloudStore.isUsingSharedFolder ? "icloud.fill" : "folder")
                            .font(.title2)
                            .foregroundColor(cloudStore.isUsingSharedFolder ? .blue : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("iCloud 云盘免费同步")
                                .font(.headline)
                            Text(cloudStore.storageDescription)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Text("使用方法：在 Mac 和 iPhone 上分别点击下方按钮，选择「iCloud 云盘」里的同一个文件夹（例如新建一个 FocusedData 文件夹），即可免付费开发者账号自动同步待办、支出与周期倒计时。")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    if !cloudStore.syncStatusMessage.isEmpty {
                        Text(cloudStore.syncStatusMessage)
                            .font(.footnote)
                            .foregroundColor(.blue)
                    }

                    Button(action: {
                        viewModel.showSyncSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            viewModel.showFolderPicker = true
                        }
                    }) {
                        Label("选择 iCloud 云盘文件夹", systemImage: "folder.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    if cloudStore.isUsingSharedFolder {
                        Button(action: {
                            cloudStore.refreshNow(showFeedback: true)
                            AppleRemindersStore.shared.reloadFromCloud()
                        }) {
                            Label("立即从云盘拉取最新数据", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button("恢复本地默认存储", role: .destructive) {
                            cloudStore.resetToLocalDefault()
                        }
                        .frame(maxWidth: .infinity)
                    }

                    Spacer()
                }
                .padding()
                .navigationTitle("云盘同步设置")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { viewModel.showSyncSheet = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .fileImporter(
            isPresented: $viewModel.showFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                cloudStore.applySelectedSyncFolder(url)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") {
                    dismissKeyboard()
                }
                .font(.system(size: 14, weight: .semibold))
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                cloudStore.refreshNow()
                AppleRemindersStore.shared.reloadFromCloud()
                RoutineCountdownStore.shared.reconcileAndRefresh()
            }
        }
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "focused" else { return }
            switch url.host?.lowercased() {
            case "todo":
                viewModel.selectedTab = 0
            case "reminders":
                viewModel.selectedTab = 1
            case "countdown":
                viewModel.selectedTab = 2
            case "expense":
                viewModel.selectedTab = 3
            default:
                break
            }
        }
        .overlay(alignment: .top) {
            if !cloudStore.syncStatusMessage.isEmpty {
                Text(cloudStore.syncStatusMessage)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.blue.opacity(0.92))
                    .clipShape(Capsule())
                    .shadow(color: Color.black.opacity(0.15), radius: 4, x: 0, y: 2)
                    .padding(.top, 52)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
    }

    private var syncButton: some View {
        Button(action: { viewModel.showSyncSheet = true }) {
            Image(systemName: cloudStore.isUsingSharedFolder ? "icloud.fill" : "icloud.slash")
                .foregroundColor(cloudStore.isUsingSharedFolder ? .blue : .secondary)
        }
    }

    private var refreshButton: some View {
        Button(action: {
            cloudStore.refreshNow(showFeedback: true)
            AppleRemindersStore.shared.reloadFromCloud()
        }) {
            Image(systemName: "arrow.clockwise")
                .rotationEffect(.degrees(cloudStore.isRefreshing ? 360 : 0))
                .animation(cloudStore.isRefreshing ? .linear(duration: 0.45) : .default, value: cloudStore.isRefreshing)
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}
#endif
