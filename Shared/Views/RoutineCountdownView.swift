import SwiftUI
import Combine
import UserNotifications

final class RoutineNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = RoutineNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}

final class RoutineCountdownStore: ObservableObject {
    static let shared = RoutineCountdownStore()

    @Published var items: [RoutineCountdownItem] = []
    @Published var newTitle: String = "喝水"
    @Published var newMinutesText: String = "45"
    @Published var newStartHour: Int = 9
    @Published var newEndHour: Int = 21
    @Published var newActiveHoursEnabled: Bool = true

    private let storageKey = "FocusedRoutineCountdownsV1"
    private let notificationPrefix = "focused-routine-"
    private var tickTimer: Timer?

    private init() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil {
            center.delegate = RoutineNotificationDelegate.shared
        }
        center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
            if granted {
                DispatchQueue.main.async {
                    self?.rescheduleAllNotifications()
                }
            }
        }

        load()
        if items.isEmpty {
            let now = Date()
            let mins = 45
            items = [
                RoutineCountdownItem(
                    title: "喝水",
                    intervalMinutes: mins,
                    startHour: 9,
                    endHour: 21,
                    isEnabled: true,
                    remainingSeconds: mins * 60,
                    isRunning: true,
                    activeHoursEnabled: true,
                    nextFireDate: initialFireDate(from: now, intervalMinutes: mins, startHour: 9, endHour: 21, activeHoursEnabled: true)
                )
            ]
            save()
        } else {
            reconcileClock(now: Date())
        }

        startTicker()
        rescheduleAllNotifications()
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

    private func initialFireDate(
        from now: Date,
        intervalMinutes: Int,
        startHour: Int,
        endHour: Int,
        activeHoursEnabled: Bool
    ) -> Date {
        let temp = RoutineCountdownItem(
            title: "",
            intervalMinutes: intervalMinutes,
            startHour: startHour,
            endHour: endHour,
            isEnabled: true,
            remainingSeconds: max(1, intervalMinutes) * 60,
            isRunning: true,
            activeHoursEnabled: activeHoursEnabled
        )
        let candidate = now.addingTimeInterval(Double(max(1, intervalMinutes) * 60))
        return adjustIntoActiveWindow(candidate, for: temp)
    }

    private func nextActiveWindowStart(after date: Date, startHour: Int) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: date)
        comps.hour = startHour
        comps.minute = 0
        comps.second = 0
        if let sameDay = cal.date(from: comps), sameDay > date {
            return sameDay
        }
        if let sameDay = cal.date(from: comps),
           let nextDay = cal.date(byAdding: .day, value: 1, to: sameDay) {
            return nextDay
        }
        return date.addingTimeInterval(3600)
    }

    private func adjustIntoActiveWindow(_ date: Date, for item: RoutineCountdownItem) -> Date {
        guard item.activeHoursEnabled, item.startHour != item.endHour else { return date }
        if isWithinActiveHours(item, now: date) {
            return date
        }
        return nextActiveWindowStart(after: date, startHour: item.startHour)
    }

    private func nextFireDate(after base: Date, for item: RoutineCountdownItem) -> Date {
        let interval = TimeInterval(max(1, item.intervalMinutes) * 60)
        var candidate = base.addingTimeInterval(interval)
        guard item.activeHoursEnabled, item.startHour != item.endHour else {
            return candidate
        }
        var safety = 0
        while !isWithinActiveHours(item, now: candidate) && safety < 24 {
            safety += 1
            candidate = nextActiveWindowStart(after: candidate, startHour: item.startHour)
        }
        return candidate
    }

    func reconcileAndRefresh() {
        reconcileClock(now: Date())
        rescheduleAllNotifications()
    }

    private func reconcileClock(now: Date) {
        var didChange = false
        for i in items.indices {
            guard items[i].isEnabled, items[i].isRunning else { continue }
            let interval = Double(max(1, items[i].intervalMinutes) * 60)

            var fire: Date
            if let existing = items[i].nextFireDate {
                fire = existing
            } else {
                let rem = Double(max(1, items[i].remainingSeconds))
                fire = adjustIntoActiveWindow(now.addingTimeInterval(rem), for: items[i])
                didChange = true
            }

            if fire <= now {
                let step = max(60.0, interval)
                let missed = floor(now.timeIntervalSince(fire) / step)
                if missed > 0 {
                    fire = fire.addingTimeInterval(missed * step)
                }
                while fire <= now {
                    fire = nextFireDate(after: fire, for: items[i])
                }
                didChange = true
            } else if !isWithinActiveHours(items[i], now: fire) {
                fire = adjustIntoActiveWindow(fire, for: items[i])
                didChange = true
            }

            let newRemaining = max(0, Int(ceil(fire.timeIntervalSince(now))))
            if items[i].nextFireDate != fire {
                items[i].nextFireDate = fire
                didChange = true
            }
            if items[i].remainingSeconds != newRemaining {
                items[i].remainingSeconds = newRemaining
            }
        }
        if didChange {
            save()
        }
    }

    func addItem() {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let mins = max(1, Int(newMinutesText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 45)
        guard !trimmed.isEmpty else { return }
        let now = Date()
        let fire = initialFireDate(
            from: now,
            intervalMinutes: mins,
            startHour: newStartHour,
            endHour: newEndHour,
            activeHoursEnabled: newActiveHoursEnabled
        )
        let item = RoutineCountdownItem(
            title: trimmed,
            intervalMinutes: mins,
            startHour: newStartHour,
            endHour: newEndHour,
            isEnabled: true,
            remainingSeconds: max(1, Int(ceil(fire.timeIntervalSince(now)))),
            isRunning: true,
            activeHoursEnabled: newActiveHoursEnabled,
            nextFireDate: fire
        )
        items.append(item)
        save()
        rescheduleAllNotifications()
    }

    func deleteItem(id: UUID) {
        items.removeAll { $0.id == id }
        save()
        rescheduleAllNotifications()
    }

    func toggleRunning(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let now = Date()
        if items[idx].isRunning {
            if let fire = items[idx].nextFireDate {
                items[idx].remainingSeconds = max(1, Int(ceil(fire.timeIntervalSince(now))))
            }
            items[idx].nextFireDate = nil
            items[idx].isRunning = false
        } else {
            let rem = max(1, items[idx].remainingSeconds)
            let fire = adjustIntoActiveWindow(now.addingTimeInterval(Double(rem)), for: items[idx])
            items[idx].nextFireDate = fire
            items[idx].remainingSeconds = max(1, Int(ceil(fire.timeIntervalSince(now))))
            items[idx].isRunning = true
        }
        save()
        rescheduleAllNotifications()
    }

    func resetItem(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let now = Date()
        let secs = max(1, items[idx].intervalMinutes) * 60
        if items[idx].isRunning {
            let fire = adjustIntoActiveWindow(now.addingTimeInterval(Double(secs)), for: items[idx])
            items[idx].nextFireDate = fire
            items[idx].remainingSeconds = max(1, Int(ceil(fire.timeIntervalSince(now))))
        } else {
            items[idx].remainingSeconds = secs
            items[idx].nextFireDate = nil
        }
        save()
        rescheduleAllNotifications()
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
        var didAdvance = false
        for i in items.indices {
            guard items[i].isEnabled, items[i].isRunning else { continue }
            guard let fire = items[i].nextFireDate else {
                let rem = Double(max(1, items[i].remainingSeconds))
                items[i].nextFireDate = adjustIntoActiveWindow(now.addingTimeInterval(rem), for: items[i])
                didAdvance = true
                continue
            }

            if fire <= now {
                var nextFire = fire
                while nextFire <= now {
                    nextFire = nextFireDate(after: nextFire, for: items[i])
                }
                items[i].nextFireDate = nextFire
                items[i].remainingSeconds = max(1, Int(ceil(nextFire.timeIntervalSince(now))))
                didAdvance = true
            } else {
                let newRem = max(0, Int(ceil(fire.timeIntervalSince(now))))
                if items[i].remainingSeconds != newRem {
                    items[i].remainingSeconds = newRem
                }
            }
        }
        if didAdvance {
            save()
            rescheduleAllNotifications()
        }
    }

    /// 将每个运行中倒计时未来最多 16 次提醒提前交给系统 UNUserNotificationCenter，
    /// 后台、锁屏、重启手机后都能准时弹出（自动跳过非执行时段）。
    func rescheduleAllNotifications() {
        let center = UNUserNotificationCenter.current()
        let snapshot = items
        let prefix = notificationPrefix
        let now = Date()

        center.getPendingNotificationRequests { [weak self] requests in
            guard let self = self else { return }
            let staleIds = requests
                .map { $0.identifier }
                .filter { $0.hasPrefix(prefix) }
            if !staleIds.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: staleIds)
            }

            // iOS 最多允许 64 条待发本地通知，按项目数量均分预算，单项最多 16 条
            let activeItems = snapshot.filter { $0.isEnabled && $0.isRunning }
            guard !activeItems.isEmpty else { return }
            let perItemLimit = max(1, min(16, 60 / activeItems.count))

            for item in activeItems {
                var fire = item.nextFireDate ?? self.adjustIntoActiveWindow(
                    now.addingTimeInterval(Double(max(1, item.remainingSeconds))),
                    for: item
                )
                for idx in 0..<perItemLimit {
                    if fire <= now {
                        fire = self.nextFireDate(after: fire, for: item)
                    }
                    if !self.isWithinActiveHours(item, now: fire) {
                        fire = self.adjustIntoActiveWindow(fire, for: item)
                    }
                    let interval = fire.timeIntervalSince(now)
                    if interval >= 1.0 {
                        let content = UNMutableNotificationContent()
                        content.title = "Focused 周期倒计时"
                        content.body = "已满 \(item.intervalMinutes) 分钟，该「\(item.title)」了！"
                        content.sound = .default

                        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
                        let request = UNNotificationRequest(
                            identifier: "\(prefix)\(item.id.uuidString)-\(idx)",
                            content: content,
                            trigger: trigger
                        )
                        center.add(request)
                    }
                    fire = self.nextFireDate(after: fire, for: item)
                }
            }
        }
    }

    /// 仅保存在本机 UserDefaults，手机与电脑独立计时互不覆盖
    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([RoutineCountdownItem].self, from: data) else {
            return
        }
        items = decoded
    }
}

struct RoutineCountdownView: View {
    @ObservedObject var store = RoutineCountdownStore.shared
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
                Text("本机独立计时 · 后台自动提醒")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            #if os(macOS)
            .background(WindowDragHandleView())
            #endif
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
