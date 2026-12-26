import SwiftUI
import Combine
import UserNotifications

final class RoutineCountdownStore: ObservableObject {
    static let shared = RoutineCountdownStore()

    @Published var items: [RoutineCountdownItem] = []
    @Published var newTitle: String = "喝水"
    @Published var newMinutesText: String = "45"
    @Published var newStartHour: Int = 9
    @Published var newEndHour: Int = 21
    @Published var newActiveHoursEnabled: Bool = true

    private let subdirectory = "FocusedRoutine"
    private let fileName = "routines.json"
    private let storageKey = "FocusedRoutineCountdownsV1"
    private var tickTimer: Timer?
    private var lastNotificationTime: [UUID: Date] = [:]
    private var cloudObserver: AnyCancellable?

    private init() {
        load()
        if items.isEmpty {
            items = [
                RoutineCountdownItem(
                    title: "喝水",
                    intervalMinutes: 45,
                    startHour: 9,
                    endHour: 21,
                    isEnabled: true,
                    remainingSeconds: 45 * 60,
                    isRunning: true,
                    activeHoursEnabled: true
                )
            ]
            save()
        }
        startTicker()

        cloudObserver = NotificationCenter.default.publisher(for: .iCloudStoreDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.load()
            }
    }

    deinit {
        tickTimer?.invalidate()
    }

    func isWithinActiveHours(_ item: RoutineCountdownItem, now: Date = Date()) -> Bool {
        guard item.activeHoursEnabled else { return true }
        let hour = Calendar.current.component(.hour, from: now)
        if item.startHour == item.endHour {
            return true
        } else if item.startHour < item.endHour {
            return hour >= item.startHour && hour < item.endHour
        } else {
            return hour >= item.startHour || hour < item.endHour
        }
    }

    func addItem() {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let mins = max(1, Int(newMinutesText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 45)
        guard !trimmed.isEmpty else { return }
        let item = RoutineCountdownItem(
            title: trimmed,
            intervalMinutes: mins,
            startHour: newStartHour,
            endHour: newEndHour,
            isEnabled: true,
            remainingSeconds: mins * 60,
            isRunning: true,
            activeHoursEnabled: newActiveHoursEnabled
        )
        items.append(item)
        save()
    }

    func deleteItem(id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    func toggleRunning(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isRunning.toggle()
        save()
    }

    func resetItem(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].remainingSeconds = max(1, items[idx].intervalMinutes) * 60
        save()
    }

    func formatRemaining(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, sec)
        }
        return String(format: "%02d:%02d", m, sec)
    }

    private func startTicker() {
        tickTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func tick() {
        let now = Date()
        var changed = false
        for i in items.indices {
            guard items[i].isEnabled, items[i].isRunning else { continue }
            guard isWithinActiveHours(items[i], now: now) else { continue }
            items[i].remainingSeconds -= 1
            changed = true
            if items[i].remainingSeconds <= 0 {
                let item = items[i]
                sendReminderNotification(for: item, now: now)
                items[i].remainingSeconds = max(1, item.intervalMinutes) * 60
            }
        }
        if changed {
            let sec = Calendar.current.component(.second, from: now)
            if sec == 0 {
                save()
            }
        }
    }

    /// 带防重复冷却的通知，避免睡眠唤醒后连续补发多条通知
    private func sendReminderNotification(for item: RoutineCountdownItem, now: Date) {
        if let last = lastNotificationTime[item.id], now.timeIntervalSince(last) < 55 {
            return
        }
        lastNotificationTime[item.id] = now

        let content = UNMutableNotificationContent()
        content.title = "Focused 周期倒计时"
        content.body = "已满 \(item.intervalMinutes) 分钟，该「\(item.title)」了！"
        content.sound = .default

        // 使用固定 identifier 覆盖旧的同项未读通知，防止堆积
        let request = UNNotificationRequest(
            identifier: "routine-\(item.id.uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func save() {
        ICloudJSONStore.shared.save(items, subdirectory: subdirectory, fileName: fileName)
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func load() {
        if let decoded = ICloudJSONStore.shared.load(
            [RoutineCountdownItem].self,
            subdirectory: subdirectory,
            fileName: fileName
        ) {
            items = decoded
            return
        }
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([RoutineCountdownItem].self, from: data) {
            items = decoded
        }
    }
}

struct RoutineCountdownView: View {
    @ObservedObject var store = RoutineCountdownStore.shared
    @ObservedObject var cloudStore = ICloudJSONStore.shared
    var showsMacWindowBar: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            #if os(macOS)
            if showsMacWindowBar {
                MacSubViewWindowBar()
            }
            #endif

            HStack {
                Text("周期倒计时")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                if !cloudStore.syncStatusMessage.isEmpty {
                    Text(cloudStore.syncStatusMessage)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.blue)
                } else {
                    Text("时段内自动循环提醒")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                #if os(macOS)
                Button(action: { cloudStore.refreshNow(showFeedback: true) }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.blue)
                        .rotationEffect(.degrees(cloudStore.isRefreshing ? 360 : 0))
                        .animation(cloudStore.isRefreshing ? .linear(duration: 0.45) : .default, value: cloudStore.isRefreshing)
                }
                .buttonStyle(.plain)
                .help("刷新 iCloud 同步数据")
                #endif
            }
            .padding(.top, showsMacWindowBar ? 16 : 6)

            // 新增倒计时表单
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    TextField("名称（如 喝水）", text: $store.newTitle)
                        .textFieldStyle(.roundedBorder)
                    TextField("分钟", text: $store.newMinutesText)
                        .textFieldStyle(.roundedBorder)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .frame(width: 60)
                    Text("分")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                HStack(spacing: 6) {
                    #if os(macOS)
                    Toggle("时段", isOn: $store.newActiveHoursEnabled)
                        .font(.system(size: 11))
                        .toggleStyle(.checkbox)
                    #else
                    Toggle("时段", isOn: $store.newActiveHoursEnabled)
                        .font(.system(size: 11))
                        .labelsHidden()
                    Text("时段")
                        .font(.system(size: 11))
                    #endif

                    if store.newActiveHoursEnabled {
                        Picker("", selection: $store.newStartHour) {
                            ForEach(0..<24, id: \.self) { h in
                                Text(String(format: "%02d:00", h)).tag(h)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 72)

                        Text("至")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)

                        Picker("", selection: $store.newEndHour) {
                            ForEach(0..<24, id: \.self) { h in
                                Text(String(format: "%02d:00", h)).tag(h)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 72)
                    }
                    Spacer()
                    Button(action: { store.addItem() }) {
                        Text("添加")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.blue)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.045))
            .cornerRadius(12)

            // 倒计时列表
            if store.items.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text("暂无倒计时，先添加一个吧")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(store.items) { item in
                            let inWindow = store.isWithinActiveHours(item)
                            let statusText: String = {
                                if !item.isRunning { return "已暂停" }
                                if !inWindow {
                                    return String(format: "时段外 · %02d:00 恢复", item.startHour)
                                }
                                return "运行中"
                            }()
                            let statusColor: Color = (!item.isRunning) ? .secondary : (inWindow ? .green : .orange)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.title)
                                        .font(.system(size: 13, weight: .bold))
                                    Text("\(item.intervalMinutes) 分钟")
                                        .font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.12))
                                        .foregroundColor(.blue)
                                        .clipShape(Capsule())
                                    Spacer()
                                    Text(statusText)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(statusColor)
                                }

                                HStack {
                                    Text(store.formatRemaining(item.remainingSeconds))
                                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                                        .foregroundColor(inWindow && item.isRunning ? .primary : .secondary)
                                    Spacer()
                                    Button(action: { store.toggleRunning(id: item.id) }) {
                                        Image(systemName: item.isRunning ? "pause.fill" : "play.fill")
                                            .font(.system(size: 11))
                                            .padding(6)
                                            .background(Color.primary.opacity(0.08))
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)

                                    Button(action: { store.resetItem(id: item.id) }) {
                                        Image(systemName: "arrow.counterclockwise")
                                            .font(.system(size: 11))
                                            .padding(6)
                                            .background(Color.primary.opacity(0.08))
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)

                                    Button(action: { store.deleteItem(id: item.id) }) {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                            .padding(6)
                                            .background(Color.primary.opacity(0.06))
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                }

                                Text(item.activeHoursEnabled
                                     ? String(format: "执行时段：%02d:00 – %02d:00", item.startHour, item.endHour)
                                     : "执行时段：全天")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(inWindow && item.isRunning ? Color.blue.opacity(0.22) : Color.primary.opacity(0.08), lineWidth: 1)
                            )
                            .cornerRadius(12)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PlatformColor.windowBackground)
    }
}
