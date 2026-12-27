import WidgetKit
import SwiftUI

struct FocusedWidgetItem: Identifiable {
    let id: String
    let title: String
}

struct FocusedWidgetEntry: TimelineEntry {
    let date: Date
    let items: [FocusedWidgetItem]
    let totalCount: Int
}

struct FocusedWidgetProvider: TimelineProvider {
    private let appGroupSuite = "group.com.ysccccc.FocusedApp"
    private let todoTitlesKey = "FocusedWidgetTodoTitles"

    func placeholder(in context: Context) -> FocusedWidgetEntry {
        FocusedWidgetEntry(
            date: Date(),
            items: [
                FocusedWidgetItem(id: "1", title: "完成今日核心任务"),
                FocusedWidgetItem(id: "2", title: "整理待办与支出")
            ],
            totalCount: 2
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (FocusedWidgetEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FocusedWidgetEntry>) -> Void) {
        let entry = loadEntry()
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private func loadEntry() -> FocusedWidgetEntry {
        if let sharedDefaults = UserDefaults(suiteName: appGroupSuite),
           let titles = sharedDefaults.stringArray(forKey: todoTitlesKey),
           !titles.isEmpty {
            let cleaned = titles
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let items = cleaned.prefix(4).enumerated().map { idx, title in
                FocusedWidgetItem(id: "\(idx)_\(title)", title: title)
            }
            return FocusedWidgetEntry(date: Date(), items: items, totalCount: cleaned.count)
        }
        return FocusedWidgetEntry(date: Date(), items: [], totalCount: 0)
    }
}

struct FocusedWidgetEntryView: View {
    @Environment(\.widgetFamily) var family
    var entry: FocusedWidgetEntry

    private var dateTitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f.string(from: entry.date)
    }

    private var weekdayTitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEEE"
        return f.string(from: entry.date)
    }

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
                if entry.totalCount > 0 {
                    Text("\(entry.totalCount)")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0.90, green: 0.56, blue: 0.04))
                }
            }

            if entry.items.isEmpty {
                Spacer()
                VStack(alignment: .leading, spacing: 2) {
                    Text(dateTitle)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                    Text(weekdayTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.secondary)
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.right.circle.fill")
                        .font(.system(size: 11))
                    Text("打开待办清单")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(Color(red: 0.85, green: 0.50, blue: 0.02))
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.items.prefix(3)) { item in
                        HStack(spacing: 5) {
                            Circle()
                                .stroke(Color.orange, lineWidth: 1.4)
                                .frame(width: 7, height: 7)
                            Text(item.title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(2)
        .widgetURL(URL(string: "focused://todo"))
    }

    private var mediumView: some View {
        HStack(spacing: 12) {
            // 左侧：快捷入口（一键直达待办 / 记账 / 提醒 / 倒计时）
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
            .frame(width: entry.items.isEmpty ? nil : 126)

            if !entry.items.isEmpty {
                Divider()

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("我的待办")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(entry.totalCount) 项")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundColor(Color(red: 0.90, green: 0.56, blue: 0.04))
                    }

                    ForEach(entry.items.prefix(3)) { item in
                        HStack(spacing: 6) {
                            Circle()
                                .stroke(Color.orange, lineWidth: 1.5)
                                .frame(width: 8, height: 8)
                            Text(item.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text(dateTitle)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                    Text(weekdayTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("独立专注空间")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(red: 0.85, green: 0.50, blue: 0.02))
                    Text("点击左侧图标直达各模块")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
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
        .description("独立快捷面板：一键直达待办、提醒、倒计时与记账。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
