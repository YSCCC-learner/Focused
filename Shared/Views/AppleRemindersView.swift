import SwiftUI
import Combine
import EventKit
import UserNotifications
#if os(macOS)
import AppKit
#else
import WidgetKit
#endif

final class AppleRemindersStore: ObservableObject {
    static let shared = AppleRemindersStore()

    @Published var items: [AppleReminderItem] = []
    @Published var archivedItems: [ArchivedReminderItem] = []
    @Published var newTitle: String = ""
    @Published var newDueDate: Date = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
    @Published var newRepeat: AppleReminderRepeat = .none
    @Published var showArchive: Bool = false
    @Published var lastArchivedId: UUID? = nil
    @Published var lastArchivedTitle: String = ""
    @Published var editingItemId: UUID? = nil
    @Published var editingTitle: String = ""
    @Published var editingDueDate: Date = Date()
    @Published var editingRepeat: AppleReminderRepeat = .none

    private let subdirectory = "FocusedReminders"
    private let itemsFileName = "reminders.json"
    private let archiveFileName = "archive.json"
    private let storageKey = "FocusedAppleRemindersV1"
    private let archiveStorageKey = "FocusedAppleRemindersArchiveV1"
    private var timer: Timer?
    private var cloudObserver: AnyCancellable?

    private init() {
        load()
        loadArchive()

        // 兼容迁移：若旧数据里有已勾选完成的项目，自动转入归档并从活跃列表移除
        let legacyDone = items.filter { $0.isCompleted }
        if !legacyDone.isEmpty {
            for old in legacyDone {
                archivedItems.insert(
                    ArchivedReminderItem(
                        title: old.title,
                        dueDate: old.dueDate,
                        repeatRule: old.repeatRule,
                        completedAt: Date(),
                        ekIdentifier: old.ekIdentifier
                    ),
                    at: 0
                )
            }
            items.removeAll { $0.isCompleted }
            save()
            saveArchive()
        }

        requestNotificationPermission()
        startChecker()

        SystemRemindersSync.shared.requestAccess { [weak self] granted in
            if granted { self?.pullFromSystemReminders() }
        }
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: SystemRemindersSync.shared.store,
            queue: .main
        ) { [weak self] _ in
            self?.pullFromSystemReminders()
        }

        cloudObserver = NotificationCenter.default.publisher(for: .iCloudStoreDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.load()
                self?.loadArchive()
            }
    }

    deinit {
        timer?.invalidate()
    }

    func pullFromSystemReminders() {
        SystemRemindersSync.shared.fetchIncomplete { [weak self] rems in
            guard let self = self else { return }
            var changed = false
            for rem in rems {
                let ekId = rem.calendarItemIdentifier
                let title = rem.title ?? ""
                guard !title.isEmpty else { continue }
                let due = rem.dueDateComponents.flatMap { Calendar.current.date(from: $0) } ?? Date()
                if !self.items.contains(where: {
                    $0.ekIdentifier == ekId || ($0.title == title && abs($0.dueDate.timeIntervalSince(due)) < 60)
                }) {
                    self.items.append(
                        AppleReminderItem(
                            title: title,
                            dueDate: due,
                            hasTime: true,
                            repeatRule: .none,
                            isCompleted: false,
                            ekIdentifier: ekId
                        )
                    )
                    changed = true
                }
            }
            if changed {
                self.items.sort { $0.dueDate < $1.dueDate }
                self.save()
            }
        }
    }

    func addReminder() {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var item = AppleReminderItem(
            title: trimmed,
            dueDate: newDueDate,
            hasTime: true,
            repeatRule: newRepeat,
            isCompleted: false
        )
        item.ekIdentifier = SystemRemindersSync.shared.upsertReminder(
            title: item.title,
            dueDate: item.dueDate,
            repeatRule: item.repeatRule,
            existingId: nil
        )
        items.append(item)
        items.sort { $0.dueDate < $1.dueDate }
        newTitle = ""
        newRepeat = .none
        save()
    }

    /// 点击完成：记录完成时间并留档，同时从提醒列表中删除
    func completeAndArchive(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let doneItem = items.remove(at: idx)
        let archived = ArchivedReminderItem(
            title: doneItem.title,
            dueDate: doneItem.dueDate,
            repeatRule: doneItem.repeatRule,
            completedAt: Date(),
            ekIdentifier: doneItem.ekIdentifier
        )
        SystemRemindersSync.shared.setCompleted(identifier: doneItem.ekIdentifier, completed: true)
        archivedItems.insert(archived, at: 0)
        lastArchivedId = archived.id
        lastArchivedTitle = archived.title
        save()
        saveArchive()
        let capturedId = archived.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            if self?.lastArchivedId == capturedId {
                self?.lastArchivedId = nil
                self?.lastArchivedTitle = ""
            }
        }
    }

    /// 回档：将已归档提醒恢复到提醒列表中（保留原标题、时间和重复规则）
    func restoreFromArchive(id: UUID) {
        guard let idx = archivedItems.firstIndex(where: { $0.id == id }) else { return }
        let archived = archivedItems.remove(at: idx)
        let restored = AppleReminderItem(
            title: archived.title,
            dueDate: archived.dueDate,
            hasTime: true,
            repeatRule: archived.repeatRule,
            isCompleted: false,
            ekIdentifier: archived.ekIdentifier
        )
        SystemRemindersSync.shared.setCompleted(identifier: archived.ekIdentifier, completed: false)
        items.append(restored)
        items.sort { $0.dueDate < $1.dueDate }
        if lastArchivedId == id {
            lastArchivedId = nil
            lastArchivedTitle = ""
        }
        save()
        saveArchive()
    }

    func startEditing(_ item: AppleReminderItem) {
        editingItemId = item.id
        editingTitle = item.title
        editingDueDate = item.dueDate
        editingRepeat = item.repeatRule
    }

    func cancelEditing() {
        editingItemId = nil
        editingTitle = ""
    }

    func saveEditing() {
        guard let id = editingItemId,
              let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = editingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        items[idx].title = trimmed
        items[idx].dueDate = editingDueDate
        items[idx].repeatRule = editingRepeat
        items[idx].notifiedDateKey = ""
        items[idx].ekIdentifier = SystemRemindersSync.shared.upsertReminder(
            title: items[idx].title,
            dueDate: items[idx].dueDate,
            repeatRule: items[idx].repeatRule,
            existingId: items[idx].ekIdentifier
        )
        items.sort { $0.dueDate < $1.dueDate }
        editingItemId = nil
        editingTitle = ""
        save()
    }

    func delete(id: UUID) {
        if editingItemId == id { cancelEditing() }
        if let target = items.first(where: { $0.id == id }) {
            SystemRemindersSync.shared.removeReminder(identifier: target.ekIdentifier)
        }
        items.removeAll { $0.id == id }
        save()
    }

    func deleteArchive(id: UUID) {
        archivedItems.removeAll { $0.id == id }
        saveArchive()
    }

    #if os(macOS)
    func openArchiveDirectory() {
        let dir = ICloudJSONStore.shared.directoryURL(subdirectory: subdirectory)
        NSWorkspace.shared.open(dir)
    }
    #endif

    var pendingCount: Int {
        items.count
    }

    func dueText(for item: AppleReminderItem) -> String {
        let cal = Calendar.current
        let f = DateFormatter()
        if cal.isDateInToday(item.dueDate) {
            f.dateFormat = "今天 HH:mm"
        } else if cal.isDateInTomorrow(item.dueDate) {
            f.dateFormat = "明天 HH:mm"
        } else {
            f.dateFormat = "M月d日 HH:mm"
        }
        return f.string(from: item.dueDate)
    }

    func completedTimeText(for date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return "完成于 " + f.string(from: date)
    }

    func isOverdue(_ item: AppleReminderItem) -> Bool {
        item.dueDate < Date()
    }

    private func startChecker() {
        timer?.invalidate()
        let t = Timer(timeInterval: 15.0, repeats: true) { [weak self] _ in
            self?.checkDueReminders()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func checkDueReminders() {
        let now = Date()
        let cal = Calendar.current
        let keyFormatter = DateFormatter()
        keyFormatter.dateFormat = "yyyy-MM-dd-HH-mm"
        var changed = false

        for i in items.indices {
            if now >= items[i].dueDate {
                let dueKey = keyFormatter.string(from: items[i].dueDate)
                if items[i].notifiedDateKey != dueKey {
                    sendNotification(title: items[i].title)
                    items[i].notifiedDateKey = dueKey
                    if items[i].repeatRule != .none {
                        var next = items[i].dueDate
                        while next <= now {
                            switch items[i].repeatRule {
                            case .daily:
                                next = cal.date(byAdding: .day, value: 1, to: next) ?? next.addingTimeInterval(86400)
                            case .weekly:
                                next = cal.date(byAdding: .day, value: 7, to: next) ?? next.addingTimeInterval(604800)
                            case .monthly:
                                next = cal.date(byAdding: .month, value: 1, to: next) ?? next.addingTimeInterval(2592000)
                            case .none:
                                break
                            }
                        }
                        items[idxSafe: i].dueDate = next
                        items[idxSafe: i].notifiedDateKey = ""
                    }
                    changed = true
                }
            }
        }
        if changed {
            save()
        }
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func sendNotification(title: String) {
        let content = UNMutableNotificationContent()
        content.title = "提醒事项"
        content.body = title
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func save() {
        ICloudJSONStore.shared.save(items, subdirectory: subdirectory, fileName: itemsFileName)
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        #if os(iOS)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private func load() {
        if let decoded = ICloudJSONStore.shared.load(
            [AppleReminderItem].self,
            subdirectory: subdirectory,
            fileName: itemsFileName
        ) {
            items = decoded
            return
        }
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([AppleReminderItem].self, from: data) {
            items = decoded
        }
    }

    private func saveArchive() {
        ICloudJSONStore.shared.save(archivedItems, subdirectory: subdirectory, fileName: archiveFileName)
        if let data = try? JSONEncoder().encode(archivedItems) {
            UserDefaults.standard.set(data, forKey: archiveStorageKey)
        }
    }

    private func loadArchive() {
        if let decoded = ICloudJSONStore.shared.load(
            [ArchivedReminderItem].self,
            subdirectory: subdirectory,
            fileName: archiveFileName
        ) {
            archivedItems = decoded
            return
        }
        if let data = UserDefaults.standard.data(forKey: archiveStorageKey),
           let decoded = try? JSONDecoder().decode([ArchivedReminderItem].self, from: data) {
            archivedItems = decoded
        }
    }
}

private extension Array {
    subscript(idxSafe index: Int) -> Element {
        get { self[index] }
        set { self[index] = newValue }
    }
}

// MARK: - Apple 提醒事项风格视图
struct AppleRemindersView: View {
    @ObservedObject var store = AppleRemindersStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 顶部标题与归档切换
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(store.showArchive ? "完成归档" : "提醒事项")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(Color(red: 0.14, green: 0.48, blue: 1.0))
                Spacer()
                #if os(macOS)
                if store.showArchive {
                    Button(action: { store.openArchiveDirectory() }) {
                        Text("打开文件")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                #endif
                Button(action: { store.showArchive.toggle() }) {
                    Text(store.showArchive ? "返回提醒" : "归档 (\(store.archivedItems.count))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color(red: 0.14, green: 0.48, blue: 1.0))
                }
                .buttonStyle(.plain)
                Text("\(store.showArchive ? store.archivedItems.count : store.pendingCount)")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 4)

            if store.showArchive {
                archiveListView
            } else {
                activeRemindersView
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(
            Group {
                if !store.showArchive, let undoId = store.lastArchivedId {
                    HStack(spacing: 8) {
                        Text("已归档「\(store.lastArchivedTitle)」")
                            .font(.system(size: 11))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Spacer()
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                store.restoreFromArchive(id: undoId)
                            }
                        }) {
                            Text("撤销")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(Color(red: 0.14, green: 0.48, blue: 1.0))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(PlatformColor.windowBackground)
                    .cornerRadius(10)
                    .shadow(color: Color.black.opacity(0.15), radius: 6, x: 0, y: 2)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            },
            alignment: .bottom
        )
    }

    private var archiveListView: some View {
        Group {
            if store.archivedItems.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text("暂无已完成的归档记录")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(store.archivedItems.enumerated()), id: \.element.id) { idx, rec in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundColor(Color(red: 0.14, green: 0.48, blue: 1.0))
                                    .padding(.top, 2)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(rec.title)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(.primary)
                                    Text(store.completedTimeText(for: rec.completedAt))
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }

                                Spacer()

                                Button(action: {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        store.restoreFromArchive(id: rec.id)
                                    }
                                }) {
                                    HStack(spacing: 2) {
                                        Image(systemName: "arrow.uturn.backward")
                                            .font(.system(size: 10, weight: .semibold))
                                        Text("回档")
                                            .font(.system(size: 10, weight: .medium))
                                    }
                                    .foregroundColor(Color(red: 0.14, green: 0.48, blue: 1.0))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color(red: 0.14, green: 0.48, blue: 1.0).opacity(0.12))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 1)

                                Button(action: { store.deleteArchive(id: rec.id) }) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary.opacity(0.7))
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 3)
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 6)

                            if idx < store.archivedItems.count - 1 {
                                Divider()
                                    .padding(.leading, 32)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }

    private var activeRemindersView: some View {
        Group {
            // 新建提醒卡片（半透明磨砂层）
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(Color(red: 0.14, green: 0.48, blue: 1.0))
                    TextField("新提醒...", text: $store.newTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .onSubmit { store.addReminder() }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.32))
                .cornerRadius(9)

                HStack(spacing: 6) {
                    DatePicker("", selection: $store.newDueDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .scaleEffect(0.88, anchor: .leading)

                    Picker("", selection: $store.newRepeat) {
                        ForEach(AppleReminderRepeat.allCases) { rule in
                            Text(rule.rawValue).tag(rule)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 68)

                    Spacer()

                    Button(action: { store.addReminder() }) {
                        Text("添加")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(Color(red: 0.14, green: 0.48, blue: 1.0))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.28))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.35), lineWidth: 0.8)
            )
            .cornerRadius(12)

            if store.items.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text("没有提醒事项")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(store.items.enumerated()), id: \.element.id) { idx, item in
                            if store.editingItemId == item.id {
                                VStack(spacing: 6) {
                                    TextField("编辑提醒...", text: $store.editingTitle)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 13))
                                        .onSubmit { store.saveEditing() }
                                    HStack(spacing: 6) {
                                        DatePicker("", selection: $store.editingDueDate, displayedComponents: [.date, .hourAndMinute])
                                            .labelsHidden()
                                            .datePickerStyle(.compact)
                                            .scaleEffect(0.86, anchor: .leading)
                                        Picker("", selection: $store.editingRepeat) {
                                            ForEach(AppleReminderRepeat.allCases) { rule in
                                                Text(rule.rawValue).tag(rule)
                                            }
                                        }
                                        .labelsHidden()
                                        .frame(width: 64)
                                        Spacer()
                                        Button("取消") { store.cancelEditing() }
                                            .font(.system(size: 11))
                                            .buttonStyle(.plain)
                                            .foregroundColor(.secondary)
                                        Button("保存") { store.saveEditing() }
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3)
                                            .background(Color(red: 0.14, green: 0.48, blue: 1.0))
                                            .clipShape(Capsule())
                                            .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 6)
                            } else {
                                HStack(alignment: .top, spacing: 10) {
                                    Button(action: {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            store.completeAndArchive(id: item.id)
                                        }
                                    }) {
                                        ZStack {
                                            Circle()
                                                .fill(Color.primary.opacity(0.001))
                                                .frame(width: 26, height: 26)
                                            Circle()
                                                .stroke(Color.secondary.opacity(0.65), lineWidth: 1.8)
                                                .frame(width: 18, height: 18)
                                        }
                                        .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.top, -1)
                                    .padding(.horizontal, -4)

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundColor(.primary)
                                        HStack(spacing: 6) {
                                            Text(store.dueText(for: item))
                                                .font(.system(size: 11))
                                                .foregroundColor(store.isOverdue(item) ? .red : .secondary)
                                            if item.repeatRule != .none {
                                                HStack(spacing: 2) {
                                                    Image(systemName: "repeat")
                                                        .font(.system(size: 9))
                                                    Text(item.repeatRule.rawValue)
                                                        .font(.system(size: 10))
                                                }
                                                .foregroundColor(.secondary)
                                            }
                                        }
                                    }

                                    Spacer()

                                    Button(action: { store.startEditing(item) }) {
                                        Image(systemName: "pencil")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary.opacity(0.75))
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.top, 3)

                                    Button(action: { store.delete(id: item.id) }) {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary.opacity(0.7))
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.top, 3)
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 6)
                            }

                            if idx < store.items.count - 1 {
                                Divider()
                                    .padding(.leading, 34)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }
}
