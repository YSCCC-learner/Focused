import SwiftUI
import Combine
#if os(macOS)
import AppKit
#else
import UIKit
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
                    scrollState.contentHeight = metrics.contentHeight
                    scrollState.offsetY = metrics.offsetY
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

    func completeAndArchiveItem(listTitle: String, item: String) {
        let key = "\(listTitle)||\(item)"
        guard !completedKeys.contains(key) else { return }
        completedKeys.insert(key)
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

        completedKeys.remove("\(listTitle)||\(newText)")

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

    // MARK: - 持久化（ICloudJSONStore + UserDefaults 备份）

    private func saveData() {
        let snapshot = TodoStoreSnapshot(
            lists: lists,
            completedKeys: Array(completedKeys),
            completedRecords: completedRecords,
            updatedAt: Date()
        )
        ICloudJSONStore.shared.save(snapshot, subdirectory: subdirectory, fileName: snapshotFileName)

        UserDefaults.standard.set(Array(completedKeys), forKey: completedStorageKey)
        if let encodedRecords = try? JSONEncoder().encode(completedRecords) {
            UserDefaults.standard.set(encodedRecords, forKey: completedRecordsStorageKey)
        }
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
        } else {
            // 首次迁移：从旧 UserDefaults 恢复已完成记录并创建默认清单
            if let savedKeys = UserDefaults.standard.array(forKey: completedStorageKey) as? [String] {
                completedKeys = Set(savedKeys)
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
    }
}

// MARK: - 待办清单视图
struct TodoListView: View {
    @ObservedObject var store = TodoStore.shared

    var body: some View {
        VStack(spacing: 8) {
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
                                    HStack(alignment: .top, spacing: 8) {
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: "circle")
                                                .foregroundColor(.secondary)
                                                .font(.system(size: 14))
                                                .padding(.top, 1)

                                            Text(item)
                                                .font(.system(size: 13))
                                                .foregroundColor(.primary)
                                                .fixedSize(horizontal: false, vertical: true)

                                            Spacer()
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            store.completeAndArchiveItem(listTitle: list.title, item: item)
                                        }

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
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 8)
                                    .background(Color.primary.opacity(0.05))
                                    .cornerRadius(6)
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
    }
}
