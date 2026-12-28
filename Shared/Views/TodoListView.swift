import SwiftUI
import Combine
#if os(macOS)
import AppKit
#else
import UIKit
import WidgetKit
#endif

// MARK: - 跨平台颜色辅助
enum PlatformColor {
    static var windowBackground: Color {
        #if os(macOS)
        return Color(NSColor.windowBackgroundColor)
        #else
        return Color(UIColor.systemBackground)
        #endif
    }

    static var secondaryBackground: Color {
        #if os(macOS)
        return Color(NSColor.controlBackgroundColor)
        #else
        return Color(UIColor.secondarySystemBackground)
        #endif
    }
}

// MARK: - 自定义蓝色上下滑动条组件
private struct ScrollMetrics: Equatable {
    var contentHeight: CGFloat = 1
    var offsetY: CGFloat = 0
}

private struct ScrollMetricsKey: PreferenceKey {
    static var defaultValue = ScrollMetrics()
    static func reduce(value: inout ScrollMetrics, nextValue: () -> ScrollMetrics) {
        value = nextValue()
    }
}

final class BlueScrollState: ObservableObject {
    @Published var contentHeight: CGFloat = 1
    @Published var offsetY: CGFloat = 0
}

struct BlueScrollView<Content: View>: View {
    let spaceName: String
    @ViewBuilder let content: () -> Content
    @StateObject private var scrollState = BlueScrollState()

    init(spaceName: String = UUID().uuidString, @ViewBuilder content: @escaping () -> Content) {
        self.spaceName = spaceName
        self.content = content
    }

    var body: some View {
        GeometryReader { outer in
            let containerH = max(1, outer.size.height)
            let contentH = max(1, scrollState.contentHeight)
            let canScroll = contentH > containerH + 2
            let ratio = min(1, containerH / contentH)
            let thumbH = max(24, (containerH - 8) * ratio)
            let maxOffset = max(1, contentH - containerH)
            let progress = min(1, max(0, -scrollState.offsetY / maxOffset))
            let travel = max(0, (containerH - 8) - thumbH)

            ZStack(alignment: .topTrailing) {
                ScrollView(.vertical, showsIndicators: false) {
                    content()
                        .background(
                            GeometryReader { inner in
                                Color.clear.preference(
                                    key: ScrollMetricsKey.self,
                                    value: ScrollMetrics(
                                        contentHeight: inner.size.height,
                                        offsetY: inner.frame(in: .named(spaceName)).minY
                                    )
                                )
                            }
                        )
                }
                .coordinateSpace(name: spaceName)
                .onPreferenceChange(ScrollMetricsKey.self) { metrics in
                    let needsContentUpdate = abs(scrollState.contentHeight - metrics.contentHeight) > 0.5
                    let needsOffsetUpdate = abs(scrollState.offsetY - metrics.offsetY) > 0.5
                    guard needsContentUpdate || needsOffsetUpdate else { return }
                    DispatchQueue.main.async {
                        if abs(scrollState.contentHeight - metrics.contentHeight) > 0.5 {
                            scrollState.contentHeight = metrics.contentHeight
                        }
                        if abs(scrollState.offsetY - metrics.offsetY) > 0.5 {
                            scrollState.offsetY = metrics.offsetY
                        }
                    }
                }
                .padding(.trailing, canScroll ? 8 : 0)

                if canScroll {
                    ZStack(alignment: .top) {
                        Capsule()
                            .fill(Color.primary.opacity(0.12))
                            .frame(width: 4, height: max(0, containerH - 8))
                        Capsule()
                            .fill(Color.blue)
                            .frame(width: 4, height: thumbH)
                            .offset(y: progress * travel)
                    }
                    .padding(.vertical, 4)
                    .padding(.trailing, 3)
                    .allowsHitTesting(false)
                }
            }
        }
    }
}

// MARK: - 待办清单 Store（基于 ICloudJSONStore 跨端实时同步）
final class TodoStore: ObservableObject {
    static let shared = TodoStore()

    @Published var lists: [NoteList] = []
    @Published var selectedListId: String = "" {
        didSet {
            if !isRestoringSelection,
               let match = lists.first(where: { $0.id == selectedListId }) {
                savedListTitle = match.title
                UserDefaults.standard.set(savedListTitle, forKey: selectedListStorageKey)
            }
        }
    }
    @Published var completedKeys: Set<String> = []
    @Published var completedRecords: [CompletedTodoItem] = []
    @Published var newTodoText: String = ""
    @Published var showCompletedArchive: Bool = false

    // 新建清单状态
    @Published var showAddListSheet: Bool = false
    @Published var newListTitle: String = ""

    // 行内编辑状态
    @Published var editingTodoListTitle: String? = nil
    @Published var editingTodoOldText: String = ""
    @Published var editingTodoNewText: String = ""

    // 完成仪式感动画状态
    @Published var completingKeys: Set<String> = []
    @Published var celebrationBannerText: String? = nil
    private var celebrationDismissWork: DispatchWorkItem?

    // 专注常驻条（最多钉住 3 条待办）
    @Published var pinnedKeys: [String] = []
    private let pinnedKeysStorageKey = "Focused_PinnedTodoKeys"
    private let maxPinnedCount = 3

    private let subdirectory = "FocusedTodos"
    private let snapshotFileName = "todos.json"
    private let completedStorageKey = "Focused_CompletedKeys"
    private let selectedListStorageKey = "Focused_SelectedListTitle"
    private let completedRecordsStorageKey = "Focused_CompletedRecords"

    private var savedListTitle: String = ""
    private var isRestoringSelection: Bool = false
    private var lastAddTodoKey: String = ""
    private var lastAddTodoTime: Date = .distantPast
    private var cloudObserver: AnyCancellable?

    private init() {
        savedListTitle = UserDefaults.standard.string(forKey: selectedListStorageKey) ?? ""
        loadData()
        cloudObserver = NotificationCenter.default.publisher(for: .iCloudStoreDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.loadData()
            }
    }

    var currentList: NoteList? {
        lists.first(where: { $0.id == selectedListId }) ?? lists.first
    }

    func activeItems(for list: NoteList) -> [String] {
        var seen = Set<String>()
        return list.items.filter { item in
            guard !isCompleted(listTitle: list.title, item: item) else { return false }
            return seen.insert(item).inserted
        }
    }

    func radialTodoItems() -> [(listTitle: String, text: String)] {
        if let list = currentList {
            let items = activeItems(for: list).map { (listTitle: list.title, text: $0) }
            if !items.isEmpty { return items }
        }
        for list in lists {
            let items = activeItems(for: list).map { (listTitle: list.title, text: $0) }
            if !items.isEmpty { return items }
        }
        return []
    }

    func isCompleted(listTitle: String, item: String) -> Bool {
        completedKeys.contains("\(listTitle)||\(item)")
    }

    var pinnedTodoItems: [(listTitle: String, text: String)] {
        var result: [(listTitle: String, text: String)] = []
        var seen = Set<String>()
        for key in pinnedKeys {
            guard !completedKeys.contains(key), seen.insert(key).inserted else { continue }
            let parts = key.components(separatedBy: "||")
            guard parts.count >= 2 else { continue }
            let listTitle = parts[0]
            let itemText = parts.dropFirst().joined(separator: "||")
            guard let list = lists.first(where: { $0.title == listTitle }),
                  list.items.contains(itemText) else { continue }
            result.append((listTitle: listTitle, text: itemText))
            if result.count >= maxPinnedCount { break }
        }
        return result
    }

    func isPinnedTodo(listTitle: String, item: String) -> Bool {
        pinnedKeys.contains("\(listTitle)||\(item)")
    }

    func togglePinTodo(listTitle: String, item: String) {
        let key = "\(listTitle)||\(item)"
        guard !completedKeys.contains(key) else { return }
        if let idx = pinnedKeys.firstIndex(of: key) {
            pinnedKeys.remove(at: idx)
        } else {
            // 仅保留仍有效的常驻项，超出上限时自动移除最早钉住的 1 条
            pinnedKeys = pinnedTodoItems.map { "\($0.listTitle)||\($0.text)" }
            while pinnedKeys.count >= maxPinnedCount {
                pinnedKeys.removeFirst()
            }
            pinnedKeys.append(key)
        }
        saveData()
    }

    func clearPinnedTodos() {
        guard !pinnedKeys.isEmpty else { return }
        pinnedKeys.removeAll()
        saveData()
    }

    func createList(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let existing = lists.first(where: { $0.title == trimmed }) {
            selectedListId = existing.id
            newListTitle = ""
            showAddListSheet = false
            return
        }
        let newList = NoteList(title: trimmed, items: [])
        lists.append(newList)
        selectedListId = newList.id
        newListTitle = ""
        showAddListSheet = false
        saveData()
    }

    func deleteCurrentList() {
        guard let current = currentList, lists.count > 1 else { return }
        let prefix = "\(current.title)||"
        pinnedKeys.removeAll { $0.hasPrefix(prefix) }
        lists.removeAll { $0.id == current.id }
        selectedListId = lists.first?.id ?? ""
        saveData()
    }

    func addTodoItem(to listTitle: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let addKey = "\(listTitle)||\(trimmed)"
        let now = Date()
        if addKey == lastAddTodoKey && now.timeIntervalSince(lastAddTodoTime) < 1.5 {
            return
        }
        lastAddTodoKey = addKey
        lastAddTodoTime = now

        // 先从已完成标记里移除同名项，避免刚加就被隐藏
        completedKeys.remove(addKey)

        if let idx = lists.firstIndex(where: { $0.title == listTitle }) {
            lists[idx].items.append(trimmed)
        }
        newTodoText = ""
        saveData()
    }

    var todayCompletedCount: Int {
        let cal = Calendar.current
        return completedRecords.filter { cal.isDateInToday($0.completedDate) }.count
    }

    /// 带仪式感粒子绽放 + 触觉反馈 + 成就徽章的完成流程
    func completeWithCelebration(listTitle: String, item: String) {
        let key = "\(listTitle)||\(item)"
        guard !completedKeys.contains(key), !completingKeys.contains(key) else { return }

        triggerCompletionHaptic()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) {
            _ = completingKeys.insert(key)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.58) { [weak self] in
            guard let self = self else { return }
            withAnimation(.easeInOut(duration: 0.24)) {
                self.completingKeys.remove(key)
                self.completeAndArchiveItem(listTitle: listTitle, item: item)
            }
            let count = self.todayCompletedCount
            let msg = "✨ 已完成「\(item)」· 今日第 \(count) 项"
            withAnimation(.spring(response: 0.30, dampingFraction: 0.72)) {
                self.celebrationBannerText = msg
            }
            self.celebrationDismissWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                withAnimation(.easeOut(duration: 0.25)) {
                    if self?.celebrationBannerText == msg {
                        self?.celebrationBannerText = nil
                    }
                }
            }
            self.celebrationDismissWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
        }
    }

    private func triggerCompletionHaptic() {
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        #else
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
        #endif
    }

    func completeAndArchiveItem(listTitle: String, item: String) {
        let key = "\(listTitle)||\(item)"
        guard !completedKeys.contains(key) else { return }
        completedKeys.insert(key)
        pinnedKeys.removeAll { $0 == key }
        completedRecords.insert(
            CompletedTodoItem(listTitle: listTitle, item: item, completedDate: Date()),
            at: 0
        )
        saveData()
    }

    func restoreCompletedRecord(_ record: CompletedTodoItem) {
        let key = "\(record.listTitle)||\(record.item)"
        completedKeys.remove(key)
        completedRecords.removeAll {
            $0.id == record.id || ($0.listTitle == record.listTitle && $0.item == record.item)
        }
        // 确保原清单里仍包含该条目
        if let idx = lists.firstIndex(where: { $0.title == record.listTitle }) {
            if !lists[idx].items.contains(record.item) {
                lists[idx].items.append(record.item)
            }
        }
        saveData()
    }

    func deleteCompletedRecord(_ record: CompletedTodoItem) {
        completedRecords.removeAll { $0.id == record.id }
        saveData()
    }

    func startEditingTodo(listTitle: String, item: String) {
        editingTodoListTitle = listTitle
        editingTodoOldText = item
        editingTodoNewText = item
    }

    func cancelEditingTodo() {
        editingTodoListTitle = nil
        editingTodoOldText = ""
        editingTodoNewText = ""
    }

    func saveEditingTodo() {
        guard let listTitle = editingTodoListTitle else { return }
        let oldText = editingTodoOldText
        let newText = editingTodoNewText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newText.isEmpty else { return }
        if newText == oldText {
            cancelEditingTodo()
            return
        }

        let oldKey = "\(listTitle)||\(oldText)"
        let newKey = "\(listTitle)||\(newText)"
        completedKeys.remove(newKey)
        pinnedKeys = pinnedKeys.map { $0 == oldKey ? newKey : $0 }

        if let idx = lists.firstIndex(where: { $0.title == listTitle }) {
            lists[idx].items = lists[idx].items.map { $0 == oldText ? newText : $0 }
        }
        cancelEditingTodo()
        saveData()
    }

    func formatCompletedDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df.string(from: date)
    }

    func reloadFromCloud() {
        loadData()
    }

    func syncActiveTodosToWidget() {
        #if os(iOS)
        let activeTitles = currentList.map { activeItems(for: $0) } ?? []
        if let sharedDefaults = UserDefaults(suiteName: "group.com.ysccccc.FocusedApp") {
            sharedDefaults.set(activeTitles, forKey: "FocusedWidgetTodoTitles")
        }
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    // MARK: - 持久化（ICloudJSONStore + UserDefaults 备份）

    private func saveData() {
        let snapshot = TodoStoreSnapshot(
            lists: lists,
            completedKeys: Array(completedKeys),
            completedRecords: completedRecords,
            pinnedKeys: pinnedKeys,
            updatedAt: Date()
        )
        ICloudJSONStore.shared.save(snapshot, subdirectory: subdirectory, fileName: snapshotFileName)

        UserDefaults.standard.set(Array(completedKeys), forKey: completedStorageKey)
        UserDefaults.standard.set(pinnedKeys, forKey: pinnedKeysStorageKey)
        if let encodedRecords = try? JSONEncoder().encode(completedRecords) {
            UserDefaults.standard.set(encodedRecords, forKey: completedRecordsStorageKey)
        }
        syncActiveTodosToWidget()
    }

    private func loadData() {
        if let snapshot = ICloudJSONStore.shared.load(
            TodoStoreSnapshot.self,
            subdirectory: subdirectory,
            fileName: snapshotFileName
        ) {
            lists = snapshot.lists
            completedKeys = Set(snapshot.completedKeys)
            completedRecords = snapshot.completedRecords
            if let remotePinned = snapshot.pinnedKeys {
                pinnedKeys = remotePinned
            } else if let savedPinned = UserDefaults.standard.array(forKey: pinnedKeysStorageKey) as? [String] {
                pinnedKeys = savedPinned
            }
        } else {
            // 首次迁移：从旧 UserDefaults 恢复已完成记录并创建默认清单
            if let savedKeys = UserDefaults.standard.array(forKey: completedStorageKey) as? [String] {
                completedKeys = Set(savedKeys)
            }
            if let savedPinned = UserDefaults.standard.array(forKey: pinnedKeysStorageKey) as? [String] {
                pinnedKeys = savedPinned
            }
            if let recData = UserDefaults.standard.data(forKey: completedRecordsStorageKey),
               let decodedRecords = try? JSONDecoder().decode([CompletedTodoItem].self, from: recData) {
                completedRecords = decodedRecords
            }
            if lists.isEmpty {
                lists = [NoteList(title: "日常待办", items: [])]
                if !ICloudJSONStore.shared.hasPendingCloudPlaceholder(subdirectory: subdirectory, fileName: snapshotFileName) {
                    saveData()
                }
            }
        }

        if lists.isEmpty {
            lists = [NoteList(title: "日常待办", items: [])]
        }

        isRestoringSelection = true
        if !savedListTitle.isEmpty,
           let savedMatch = lists.first(where: { $0.title == savedListTitle }) {
            selectedListId = savedMatch.id
        } else if !lists.contains(where: { $0.id == selectedListId }) {
            selectedListId = lists.first?.id ?? ""
        }
        isRestoringSelection = false
        syncActiveTodosToWidget()
    }
}

// MARK: - 待办清单视图
struct TodoListView: View {
    @ObservedObject var store = TodoStore.shared

    var body: some View {
        VStack(spacing: 8) {
            #if os(iOS)
            let pinnedItems = store.pinnedTodoItems
            if !pinnedItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.orange)
                        Text("专注常驻")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.primary)
                        Text("\(pinnedItems.count)/3")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(.orange)
                        Spacer()
                        Button(action: { store.clearPinnedTodos() }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(Array(pinnedItems.enumerated()), id: \.offset) { _, entry in
                        let entryKey = "\(entry.listTitle)||\(entry.text)"
                        let isCompleting = store.completingKeys.contains(entryKey)
                        HStack(spacing: 8) {
                            HStack(spacing: 8) {
                                ZStack {
                                    CompletionBurstEffect(isBursting: isCompleting)
                                    Image(systemName: isCompleting ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(isCompleting ? .green : .orange)
                                        .font(.system(size: 15, weight: .semibold))
                                        .scaleEffect(isCompleting ? 1.28 : 1.0)
                                        .animation(.spring(response: 0.24, dampingFraction: 0.48), value: isCompleting)
                                }
                                .frame(width: 18, height: 18)

                                Text(entry.text)
                                    .font(.system(size: 13, weight: .medium))
                                    .strikethrough(isCompleting, color: .green)
                                    .foregroundColor(isCompleting ? .secondary : .primary)
                                    .lineLimit(1)

                                Spacer()
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                store.completeWithCelebration(listTitle: entry.listTitle, item: entry.text)
                            }

                            if !isCompleting {
                                Button(action: {
                                    store.togglePinTodo(listTitle: entry.listTitle, item: entry.text)
                                }) {
                                    Image(systemName: "pin.slash")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.orange.opacity(0.11))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.orange.opacity(0.32), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 14)
            }
            #endif

            // 清单选择与新建
            HStack(spacing: 6) {
                if !store.lists.isEmpty {
                    Picker("切换清单", selection: $store.selectedListId) {
                        ForEach(store.lists) { list in
                            Text(list.title).tag(list.id)
                        }
                    }
                    .labelsHidden()
                }

                Spacer(minLength: 4)

                Button(action: { store.showAddListSheet.toggle() }) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.blue)
                }
                .buttonStyle(.plain)
                .help("新建清单")

                if store.lists.count > 1 {
                    Button(action: { store.deleteCurrentList() }) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("删除当前清单")
                }
            }
            .padding(.horizontal, 14)

            if store.showAddListSheet {
                HStack(spacing: 6) {
                    TextField("新清单名称...", text: $store.newListTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { store.createList(title: store.newListTitle) }
                    Button("创建") {
                        store.createList(title: store.newListTitle)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("取消") {
                        store.newListTitle = ""
                        store.showAddListSheet = false
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
                .padding(.horizontal, 14)
            }

            if let list = store.currentList {
                HStack(spacing: 6) {
                    TextField("添加新待办...", text: $store.newTodoText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            store.addTodoItem(to: list.title, text: store.newTodoText)
                        }
                    Button("添加") {
                        store.addTodoItem(to: list.title, text: store.newTodoText)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)

                let activeItems = store.activeItems(for: list)
                if activeItems.isEmpty {
                    Spacer()
                    Text(list.items.isEmpty ? "这个清单里还没有待办项" : "当前清单已全部完成！")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                } else {
                    BlueScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(activeItems.enumerated()), id: \.offset) { _, item in
                                if store.editingTodoListTitle == list.title && store.editingTodoOldText == item {
                                    HStack(spacing: 6) {
                                        TextField("编辑待办...", text: $store.editingTodoNewText)
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 12))
                                            .onSubmit { store.saveEditingTodo() }

                                        Button("取消") { store.cancelEditingTodo() }
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                            .buttonStyle(.plain)

                                        Button("保存") { store.saveEditingTodo() }
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.blue)
                                            .clipShape(Capsule())
                                            .buttonStyle(.plain)
                                    }
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 8)
                                    .background(Color.primary.opacity(0.06))
                                    .cornerRadius(6)
                                } else {
                                    let itemKey = "\(list.title)||\(item)"
                                    let isCompleting = store.completingKeys.contains(itemKey)
                                    HStack(alignment: .top, spacing: 8) {
                                        HStack(alignment: .top, spacing: 8) {
                                            ZStack {
                                                CompletionBurstEffect(isBursting: isCompleting)
                                                Image(systemName: isCompleting ? "checkmark.circle.fill" : "circle")
                                                    .foregroundColor(isCompleting ? .green : .secondary)
                                                    .font(.system(size: 14, weight: isCompleting ? .bold : .regular))
                                                    .scaleEffect(isCompleting ? 1.32 : 1.0)
                                                    .animation(.spring(response: 0.24, dampingFraction: 0.48), value: isCompleting)
                                            }
                                            .frame(width: 18, height: 18)
                                            .padding(.top, 1)

                                            Text(item)
                                                .font(.system(size: 13, weight: isCompleting ? .medium : .regular))
                                                .strikethrough(isCompleting, color: .green)
                                                .foregroundColor(isCompleting ? .secondary : .primary)
                                                .fixedSize(horizontal: false, vertical: true)

                                            Spacer()
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            store.completeWithCelebration(listTitle: list.title, item: item)
                                        }

                                        if !isCompleting {
                                            let isPinned = store.isPinnedTodo(listTitle: list.title, item: item)
                                            HStack(spacing: 6) {
                                                Button(action: {
                                                    store.togglePinTodo(listTitle: list.title, item: item)
                                                }) {
                                                    Image(systemName: isPinned ? "pin.fill" : "pin")
                                                        .font(.system(size: 11))
                                                        .foregroundColor(isPinned ? .orange : .secondary.opacity(0.75))
                                                        .padding(.top, 2)
                                                }
                                                .buttonStyle(.plain)
                                                .help(isPinned ? "取消专注常驻" : "钉到专注常驻条（最多 3 条）")

                                                Button(action: {
                                                    store.startEditingTodo(listTitle: list.title, item: item)
                                                }) {
                                                    Image(systemName: "pencil")
                                                        .font(.system(size: 11))
                                                        .foregroundColor(.secondary.opacity(0.8))
                                                        .padding(.top, 2)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 8)
                                    .background(isCompleting ? Color.green.opacity(0.14) : Color.primary.opacity(0.05))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(isCompleting ? Color.green.opacity(0.45) : Color.clear, lineWidth: 1)
                                    )
                                    .cornerRadius(6)
                                    .scaleEffect(isCompleting ? 0.98 : 1.0)
                                    .opacity(isCompleting ? 0.85 : 1.0)
                                    .animation(.spring(response: 0.26, dampingFraction: 0.65), value: isCompleting)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            // 已完成归档区
            VStack(spacing: 4) {
                Button(action: { store.showCompletedArchive.toggle() }) {
                    HStack {
                        Image(systemName: store.showCompletedArchive ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10))
                        Text("已完成归档 (\(store.completedRecords.count))")
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if store.showCompletedArchive {
                    if store.completedRecords.isEmpty {
                        Text("暂无已完成记录")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        BlueScrollView {
                            VStack(spacing: 5) {
                                ForEach(store.completedRecords) { rec in
                                    HStack(alignment: .top, spacing: 6) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(rec.item)
                                                .font(.system(size: 12))
                                                .strikethrough()
                                                .foregroundColor(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                            Text("\(rec.listTitle) · \(store.formatCompletedDate(rec.completedDate))")
                                                .font(.caption2)
                                                .foregroundColor(.secondary.opacity(0.8))
                                        }
                                        Spacer()
                                        Button(action: { store.restoreCompletedRecord(rec) }) {
                                            Image(systemName: "arrow.uturn.backward")
                                                .font(.caption2)
                                                .foregroundColor(.accentColor)
                                        }
                                        .buttonStyle(.plain)
                                        .help("撤回并恢复到原清单")

                                        Button(action: { store.deleteCompletedRecord(rec) }) {
                                            Image(systemName: "trash")
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("删除这条归档记录")
                                    }
                                    .padding(6)
                                    .background(Color.primary.opacity(0.04))
                                    .cornerRadius(6)
                                }
                            }
                            .padding(.horizontal, 14)
                        }
                        .frame(maxWidth: .infinity, maxHeight: 150)
                    }
                }
            }
        }
        .overlay(
            Group {
                if let banner = store.celebrationBannerText {
                    Text(banner)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.16, green: 0.76, blue: 0.44), Color(red: 0.10, green: 0.62, blue: 0.88)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .clipShape(Capsule())
                        .shadow(color: Color.green.opacity(0.28), radius: 8, x: 0, y: 3)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            },
            alignment: .bottom
        )
    }
}

/// 完成待办瞬间的星尘礼花绽放光效
struct CompletionBurstEffect: View {
    let isBursting: Bool
    private let colors: [Color] = [
        Color(red: 1.0, green: 0.80, blue: 0.18),
        Color(red: 0.22, green: 0.82, blue: 0.48),
        Color(red: 0.18, green: 0.64, blue: 1.0),
        Color(red: 1.0, green: 0.42, blue: 0.38),
        Color(red: 0.72, green: 0.42, blue: 1.0),
        Color(red: 1.0, green: 0.72, blue: 0.20),
        Color(red: 0.20, green: 0.86, blue: 0.72),
        Color(red: 0.30, green: 0.56, blue: 1.0)
    ]

    var body: some View {
        ZStack {
            // 柔和扩散光环
            Circle()
                .stroke(Color.green.opacity(isBursting ? 0.0 : 0.7), lineWidth: isBursting ? 0.5 : 2.2)
                .frame(width: isBursting ? 34 : 14, height: isBursting ? 34 : 14)
                .opacity(isBursting ? 1 : 0)
                .animation(.easeOut(duration: 0.45), value: isBursting)

            // 8 颗彩色星尘微粒向外绽放
            ForEach(0..<8, id: \.self) { idx in
                let angle = Double(idx) * (.pi / 4.0)
                let dist: CGFloat = isBursting ? 18 : 0
                Circle()
                    .fill(colors[idx % colors.count])
                    .frame(width: isBursting ? 4.2 : 2.0, height: isBursting ? 4.2 : 2.0)
                    .offset(x: CGFloat(cos(angle)) * dist, y: CGFloat(sin(angle)) * dist)
                    .opacity(isBursting ? 0.95 : 0.0)
                    .animation(.spring(response: 0.36, dampingFraction: 0.62), value: isBursting)
            }
        }
        .allowsHitTesting(false)
    }
}
