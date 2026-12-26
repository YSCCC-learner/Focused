import WidgetKit
import SwiftUI
import EventKit

struct FocusedWidgetReminder: Identifiable {
    let id: String
    let title: String
    let dueText: String
    let isOverdue: Bool
}

struct FocusedWidgetEntry: TimelineEntry {
    let date: Date
    let reminders: [FocusedWidgetReminder]
    let totalCount: Int
    let isAuthorized: Bool
}

struct FocusedWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> FocusedWidgetEntry {
        FocusedWidgetEntry(
            date: Date(),
            reminders: [
                FocusedWidgetReminder(id: "1", title: "完成今日核心任务", dueText: "今天 15:00", isOverdue: false),
                FocusedWidgetReminder(id: "2", title: "记得喝水休息", dueText: "今天 16:30", isOverdue: false)
            ],
            totalCount: 2,
            isAuthorized: true
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (FocusedWidgetEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        fetchEntry { entry in
            completion(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FocusedWidgetEntry>) -> Void) {
        fetchEntry { entry in
            let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
            completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
        }
    }

    private func fetchEntry(completion: @escaping (FocusedWidgetEntry) -> Void) {
        let store = EKEventStore()
        let status = EKEventStore.authorizationStatus(for: .reminder)
        let authorized: Bool
        if #available(iOS 17.0, *) {
            authorized = (status == .fullAccess || status == .authorized)
        } else {
            authorized = (status == .authorized)
        }

        guard authorized else {
            completion(FocusedWidgetEntry(date: Date(), reminders: [], totalCount: 0, isAuthorized: false))
            return
        }

        let calendars = store.calendars(for: .reminder)
        let targetCalendars: [EKCalendar]
        if let focusedCal = calendars.first(where: { $0.title == "Focused" }) {
            targetCalendars = [focusedCal]
        } else if let defCal = store.defaultCalendarForNewReminders() {
            targetCalendars = [defCal]
        } else {
            targetCalendars = calendars
        }

        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: targetCalendars)
        store.fetchReminders(matching: predicate) { rems in
            let now = Date()
            let cal = Calendar.current
            let items = (rems ?? []).compactMap { rem -> (date: Date, model: FocusedWidgetReminder)? in
                let title = (rem.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return nil }
                let due = rem.dueDateComponents.flatMap { cal.date(from: $0) }
                let dueText: String
                let isOverdue: Bool
                if let d = due {
                    let f = DateFormatter()
                    if cal.isDateInToday(d) {
                        f.dateFormat = "今天 HH:mm"
                    } else if cal.isDateInTomorrow(d) {
                        f.dateFormat = "明天 HH:mm"
                    } else {
                        f.dateFormat = "M/d HH:mm"
                    }
                    dueText = f.string(from: d)
                    isOverdue = d < now
                } else {
                    dueText = "随时"
                    isOverdue = false
                }
                return (
                    due ?? Date.distantFuture,
                    FocusedWidgetReminder(id: rem.calendarItemIdentifier, title: title, dueText: dueText, isOverdue: isOverdue)
                )
            }
            .sorted { $0.date < $1.date }
            .map { $0.model }

            completion(
                FocusedWidgetEntry(
                    date: now,
                    reminders: Array(items.prefix(4)),
                    totalCount: items.count,
                    isAuthorized: true
                )
            )
        }
    }
}

struct FocusedWidgetEntryView: View {
    @Environment(\.widgetFamily) var family
    var entry: FocusedWidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        default:
            mediumView
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Color(red: 0.96, green: 0.62, blue: 0.08))
                    Text("Focused")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                Spacer()
                Text("\(entry.totalCount)")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(Color(red: 0.90, green: 0.56, blue: 0.04))
            }

            if !entry.isAuthorized {
                Spacer()
                Text("打开 Focused 授权提醒事项即可实时同步")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer()
            } else if entry.reminders.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    VStack(spacing: 4) {
                        Image(systemName: "sun.max.fill")
                            .foregroundColor(.orange)
                        Text("全部已完成")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.reminders.prefix(2)) { item in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                            Text(item.dueText)
                                .font(.system(size: 9.5))
                                .foregroundColor(item.isOverdue ? .red : .secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(2)
        .widgetURL(URL(string: "focused://reminders"))
    }

    private var mediumView: some View {
        HStack(spacing: 12) {
            // 左侧：快捷入口（一键直达待办 / 提醒 / 倒计时 / 记账）
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(red: 0.96, green: 0.62, blue: 0.08))
                    Text("Focused")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                }

                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        quickLink(title: "待办", icon: "checklist", url: "focused://todo", tint: .blue)
                        quickLink(title: "记账", icon: "yensign.circle", url: "focused://expense", tint: .orange)
                    }
                    HStack(spacing: 5) {
                        quickLink(title: "提醒", icon: "bell.fill", url: "focused://reminders", tint: .indigo)
                        quickLink(title: "倒计时", icon: "timer", url: "focused://countdown", tint: .teal)
                    }
                }
            }
            .frame(width: 126)

            Divider()

            // 右侧：实时提醒事项列表
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("待办提醒")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(entry.totalCount) 项")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(Color(red: 0.90, green: 0.56, blue: 0.04))
                }

                if !entry.isAuthorized {
                    Spacer()
                    Text("点此打开 App 授权提醒事项同步")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                } else if entry.reminders.isEmpty {
                    Spacer()
                    Text("当前没有待办提醒 🎉")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                } else {
                    ForEach(entry.reminders.prefix(3)) { item in
                        HStack(spacing: 6) {
                            Circle()
                                .stroke(item.isOverdue ? Color.red : Color.orange, lineWidth: 1.5)
                                .frame(width: 8, height: 8)
                            Text(item.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(item.dueText)
                                .font(.system(size: 9.5))
                                .foregroundColor(item.isOverdue ? .red : .secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(2)
    }

    private func quickLink(title: String, icon: String, url: String, tint: Color) -> some View {
        Link(destination: URL(string: url)!) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(tint)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.primary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 6)
            .background(tint.opacity(0.12))
            .cornerRadius(9)
        }
    }
}

@main
struct FocusedWidget: Widget {
    let kind: String = "FocusedWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: FocusedWidgetProvider()) { entry in
            FocusedWidgetEntryView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [
                            Color(red: 1.0, green: 0.98, blue: 0.91),
                            Color(red: 1.0, green: 0.94, blue: 0.80)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .configurationDisplayName("Focused 专注小组件")
        .description("实时查看待办提醒，一键直达待办、提醒、倒计时与记账。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
