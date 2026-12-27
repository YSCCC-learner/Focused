import SwiftUI
import Combine
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

final class ExpenseStore: ObservableObject {
    static let shared = ExpenseStore()
    static let categories = ["餐饮", "交通", "购物", "娱乐", "学习", "其他"]

    @Published var records: [ExpenseRecord] = []
    @Published var reports: [ExpenseReport] = []
    @Published var titleText: String = ""
    @Published var amountText: String = ""
    @Published var selectedCategory: String = "餐饮"
    @Published var selectedTab: Int = 0 // 0: 明细, 1: 反馈, 2: 表格
    @Published var exportStatus: String = ""

    // 行内编辑状态
    @Published var editingRecordId: UUID? = nil
    @Published var editingTitle: String = ""
    @Published var editingAmountText: String = ""
    @Published var editingCategory: String = "餐饮"

    // 删除撤回状态（5 秒浮条）
    @Published var lastDeletedRecord: ExpenseRecord? = nil
    private var lastDeletedIndex: Int? = nil
    private var undoDismissWork: DispatchWorkItem?

    private let subdirectory = "FocusedExpenses"
    private let recordsFileName = "expenses.json"
    private let reportsFileName = "reports.json"
    private let latestCSVFileName = "expenses_latest.csv"
    private let storageKey = "FocusedExpenseRecordsV1"
    private let reportsStorageKey = "FocusedExpenseReportsV1"

    private var reportTimer: Timer?
    private var cloudObserver: AnyCancellable?

    private init() {
        load()
        loadReports()
        checkAndGenerateScheduledReports()
        startReportScheduler()

        cloudObserver = NotificationCenter.default.publisher(for: .iCloudStoreDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.load()
                self?.loadReports()
            }
    }

    deinit {
        reportTimer?.invalidate()
    }

    var storagePathDescription: String {
        ICloudJSONStore.shared.storageDescription
    }

    var latestCSVFileURL: URL {
        ICloudJSONStore.shared.fileURL(subdirectory: subdirectory, fileName: latestCSVFileName)
    }

    #if os(macOS)
    func openStorageDirectory() {
        let dir = ICloudJSONStore.shared.directoryURL(subdirectory: subdirectory)
        NSWorkspace.shared.open(dir)
    }

    func exportCSV() {
        let csvContent = buildCSVContent()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Focused支出明细.csv"
        panel.title = "导出支出表格明细"

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try csvContent.write(to: url, atomically: true, encoding: .utf8)
                exportStatus = "已导出：\(url.lastPathComponent)"
            } catch {
                exportStatus = "导出失败：\(error.localizedDescription)"
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.exportStatus = ""
            }
        }
    }
    #endif

    func buildCSVContent() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        var lines: [String] = ["日期,项目,分类,金额"]
        for rec in records {
            let dateStr = formatter.string(from: rec.date)
            let safeTitle = "\"" + rec.title.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            let safeCat = "\"" + rec.category.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            lines.append(String(format: "%@,%@,%@,%.2f", dateStr, safeTitle, safeCat, rec.amount))
        }
        let totalSum = records.reduce(0) { $0 + $1.amount }
        lines.append(String(format: "合计,,%d笔,%.2f", records.count, totalSum))
        return "\u{FEFF}" + lines.joined(separator: "\n")
    }

    func add(title: String, amount: Double, category: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, amount > 0 else { return }
        let record = ExpenseRecord(title: cleanTitle, amount: amount, category: category, date: Date())
        records.insert(record, at: 0)
        save()
    }

    func delete(id: UUID) {
        if editingRecordId == id { cancelEditing() }
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        let removed = records.remove(at: idx)
        lastDeletedRecord = removed
        lastDeletedIndex = idx
        save()

        undoDismissWork?.cancel()
        let capturedId = removed.id
        let work = DispatchWorkItem { [weak self] in
            if self?.lastDeletedRecord?.id == capturedId {
                self?.lastDeletedRecord = nil
                self?.lastDeletedIndex = nil
            }
        }
        undoDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
    }

    func undoDelete() {
        guard let record = lastDeletedRecord else { return }
        undoDismissWork?.cancel()
        undoDismissWork = nil
        let insertIdx = min(lastDeletedIndex ?? 0, records.count)
        records.insert(record, at: insertIdx)
        lastDeletedRecord = nil
        lastDeletedIndex = nil
        save()
    }

    func startEditing(_ record: ExpenseRecord) {
        editingRecordId = record.id
        editingTitle = record.title
        editingAmountText = String(format: "%.2f", record.amount)
        editingCategory = record.category
    }

    func cancelEditing() {
        editingRecordId = nil
        editingTitle = ""
        editingAmountText = ""
    }

    func saveEditing() {
        guard let id = editingRecordId,
              let idx = records.firstIndex(where: { $0.id == id }) else { return }
        let cleanTitle = editingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAmount = editingAmountText
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, let amount = Double(normalizedAmount), amount > 0 else { return }

        records[idx].title = cleanTitle
        records[idx].amount = amount
        records[idx].category = editingCategory
        cancelEditing()
        save()
    }

    func deleteReport(id: UUID) {
        reports.removeAll { $0.id == id }
        saveReports()
    }

    var todayRecords: [ExpenseRecord] {
        let cal = Calendar.current
        return records.filter { cal.isDateInToday($0.date) }
    }

    var monthRecords: [ExpenseRecord] {
        let cal = Calendar.current
        let now = Date()
        return records.filter { cal.isDate($0.date, equalTo: now, toGranularity: .month) }
    }

    var todayTotal: Double {
        todayRecords.reduce(0) { $0 + $1.amount }
    }

    var monthTotal: Double {
        monthRecords.reduce(0) { $0 + $1.amount }
    }

    var recent7DayDailyAverage: Double {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        guard let sevenDaysAgo = cal.date(byAdding: .day, value: -7, to: startOfToday) else { return 0 }
        let past7 = records.filter { $0.date >= sevenDaysAgo && $0.date < startOfToday }
        let sum = past7.reduce(0) { $0 + $1.amount }
        return sum / 7.0
    }

    var lastMonthTotal: Double {
        let cal = Calendar.current
        guard let lastMonthDate = cal.date(byAdding: .month, value: -1, to: Date()) else { return 0 }
        return records
            .filter { cal.isDate($0.date, equalTo: lastMonthDate, toGranularity: .month) }
            .reduce(0) { $0 + $1.amount }
    }

    func topCategory(in list: [ExpenseRecord]) -> (category: String, total: Double, ratio: Double)? {
        let totalSum = list.reduce(0) { $0 + $1.amount }
        guard totalSum > 0 else { return nil }
        return Self.categories.compactMap { cat in
            let sum = list.filter { $0.category == cat }.reduce(0) { $0 + $1.amount }
            return sum > 0 ? (cat, sum, sum / totalSum) : nil
        }.max { $0.total < $1.total }
    }

    func monthBreakdown() -> [(category: String, total: Double, ratio: Double)] {
        let totalSum = monthRecords.reduce(0) { $0 + $1.amount }
        guard totalSum > 0 else { return [] }
        return Self.categories.compactMap { cat in
            let sum = monthRecords.filter { $0.category == cat }.reduce(0) { $0 + $1.amount }
            return sum > 0 ? (cat, sum, sum / totalSum) : nil
        }.sorted { $0.total > $1.total }
    }

    func dailyFeedbackText() -> String {
        let today = todayRecords
        let total = todayTotal
        if today.isEmpty {
            return "今日暂无支出记录，继续保持。"
        }
        var parts: [String] = []
        parts.append(String(format: "今日共 %d 笔，合计 ¥%.2f。", today.count, total))
        if let top = topCategory(in: today) {
            parts.append(String(format: "主要集中在「%@」（¥%.2f，占 %.0f%%）。", top.category, top.total, top.ratio * 100))
        }
        let avg7 = recent7DayDailyAverage
        if avg7 > 0 {
            let diff = total - avg7
            let pct = abs(diff) / avg7 * 100
            if diff > 0.01 {
                parts.append(String(format: "高于近 7 日日均（¥%.2f）约 %.0f%%，注意控制节奏。", avg7, pct))
            } else if diff < -0.01 {
                parts.append(String(format: "低于近 7 日日均（¥%.2f）约 %.0f%%，控制得不错。", avg7, pct))
            } else {
                parts.append(String(format: "与近 7 日日均（¥%.2f）基本持平。", avg7))
            }
        }
        return parts.joined()
    }

    func monthlyFeedbackText() -> String {
        let month = monthRecords
        let total = monthTotal
        if month.isEmpty {
            return "本月暂无支出记录。"
        }
        let dayOfMonth = max(1, Calendar.current.component(.day, from: Date()))
        let dailyAvg = total / Double(dayOfMonth)
        var parts: [String] = []
        parts.append(String(format: "本月共 %d 笔，累计 ¥%.2f，日均约 ¥%.2f。", month.count, total, dailyAvg))
        if let top = topCategory(in: month) {
            parts.append(String(format: "最大支出分类是「%@」（¥%.2f，占 %.0f%%）。", top.category, top.total, top.ratio * 100))
        }
        if let maxRec = month.max(by: { $0.amount < $1.amount }) {
            parts.append(String(format: "单笔最高：「%@」¥%.2f。", maxRec.title, maxRec.amount))
        }
        let last = lastMonthTotal
        if last > 0 {
            let diff = total - last
            let pct = abs(diff) / last * 100
            if diff > 0.01 {
                parts.append(String(format: "较上月（¥%.2f）增加 %.0f%%。", last, pct))
            } else if diff < -0.01 {
                parts.append(String(format: "较上月（¥%.2f）减少 %.0f%%。", last, pct))
            } else {
                parts.append("与上月支出基本持平。")
            }
        } else {
            parts.append("暂无上月对比数据。")
        }
        return parts.joined()
    }

    func yearlyFeedbackText(forYear year: Int) -> String {
        let cal = Calendar.current
        let yearRecords = records.filter { cal.component(.year, from: $0.date) == year }
        if yearRecords.isEmpty {
            return String(format: "%d 年暂无支出记录。", year)
        }
        let total = yearRecords.reduce(0) { $0 + $1.amount }
        let monthlyAvg = total / 12.0
        var parts: [String] = []
        parts.append(String(format: "%d 年共 %d 笔，累计 ¥%.2f，月均约 ¥%.2f。", year, yearRecords.count, total, monthlyAvg))
        if let top = topCategory(in: yearRecords) {
            parts.append(String(format: "全年最大支出分类：「%@」（¥%.2f，占 %.0f%%）。", top.category, top.total, top.ratio * 100))
        }
        var monthSums: [Int: Double] = [:]
        for rec in yearRecords {
            let m = cal.component(.month, from: rec.date)
            monthSums[m, default: 0] += rec.amount
        }
        if let peak = monthSums.max(by: { $0.value < $1.value }) {
            parts.append(String(format: "支出最高月份：%d 月（¥%.2f）。", peak.key, peak.value))
        }
        if let maxRec = yearRecords.max(by: { $0.amount < $1.amount }) {
            parts.append(String(format: "年度单笔最高：「%@」¥%.2f。", maxRec.title, maxRec.amount))
        }
        return parts.joined()
    }

    private func startReportScheduler() {
        reportTimer?.invalidate()
        let timer = Timer(timeInterval: 60.0, repeats: true) { [weak self] _ in
            self?.checkAndGenerateScheduledReports()
        }
        RunLoop.main.add(timer, forMode: .common)
        reportTimer = timer
    }

    func checkAndGenerateScheduledReports(now: Date = Date()) {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        guard let year = comps.year, let month = comps.month, let day = comps.day, let hour = comps.hour else { return }

        var didAdd = false

        // 1. 日报：每天晚上 22:00 总结
        if hour >= 22 {
            let key = String(format: "daily-%04d-%02d-%02d", year, month, day)
            if !reports.contains(where: { $0.periodKey == key }) {
                let rep = ExpenseReport(
                    kind: "日报",
                    periodKey: key,
                    title: String(format: "%04d-%02d-%02d 日报", year, month, day),
                    content: dailyFeedbackText(),
                    createdAt: now
                )
                reports.insert(rep, at: 0)
                didAdd = true
            }
        }

        // 2. 月报：每月 31 号（无 31 号的月份自动在当月最后一天触发）
        let lastDay = cal.range(of: .day, in: .month, for: now)?.count ?? 31
        if day == 31 || day == lastDay {
            let key = String(format: "monthly-%04d-%02d", year, month)
            if !reports.contains(where: { $0.periodKey == key }) {
                let rep = ExpenseReport(
                    kind: "月报",
                    periodKey: key,
                    title: String(format: "%04d 年 %02d 月月报", year, month),
                    content: monthlyFeedbackText(),
                    createdAt: now
                )
                reports.insert(rep, at: 0)
                didAdd = true
            }
        }

        // 3. 年报：每年 1 月 1 日总结上一年度
        if month == 1 && day == 1 {
            let targetYear = year - 1
            let key = String(format: "yearly-%04d", targetYear)
            if !reports.contains(where: { $0.periodKey == key }) {
                let rep = ExpenseReport(
                    kind: "年报",
                    periodKey: key,
                    title: String(format: "%04d 年度总结", targetYear),
                    content: yearlyFeedbackText(forYear: targetYear),
                    createdAt: now
                )
                reports.insert(rep, at: 0)
                didAdd = true
            }
        }

        if didAdd {
            saveReports()
        }
    }

    private func save() {
        ICloudJSONStore.shared.save(records, subdirectory: subdirectory, fileName: recordsFileName)
        ICloudJSONStore.shared.saveText(buildCSVContent(), subdirectory: subdirectory, fileName: latestCSVFileName)
    }

    private func load() {
        if let decoded = ICloudJSONStore.shared.load(
            [ExpenseRecord].self,
            subdirectory: subdirectory,
            fileName: recordsFileName
        ) {
            records = decoded
            return
        }
        // 从旧的 UserDefaults 自动迁移一次到 ICloudJSONStore
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([ExpenseRecord].self, from: data) {
            records = decoded
            save()
        }
    }

    private func saveReports() {
        ICloudJSONStore.shared.save(reports, subdirectory: subdirectory, fileName: reportsFileName)
    }

    private func loadReports() {
        if let decoded = ICloudJSONStore.shared.load(
            [ExpenseReport].self,
            subdirectory: subdirectory,
            fileName: reportsFileName
        ) {
            reports = decoded
            return
        }
        if let data = UserDefaults.standard.data(forKey: reportsStorageKey),
           let decoded = try? JSONDecoder().decode([ExpenseReport].self, from: data) {
            reports = decoded
            saveReports()
        }
    }
}

// MARK: - 支出统计视图（macOS & iOS 共用）
struct ExpenseView: View {
    @ObservedObject var store = ExpenseStore.shared
    @ObservedObject var cloudStore = ICloudJSONStore.shared
    var showsMacWindowBar: Bool = false

    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    private let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            #if os(macOS)
            if showsMacWindowBar {
                MacSubViewWindowBar()
            }
            #endif

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("支出统计")
                        .font(.system(size: 16, weight: .bold))
                    Spacer()
                    #if os(macOS)
                    Button(action: { cloudStore.refreshNow(showFeedback: true) }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .medium))
                                .rotationEffect(.degrees(cloudStore.isRefreshing ? 360 : 0))
                                .animation(cloudStore.isRefreshing ? .linear(duration: 0.45) : .default, value: cloudStore.isRefreshing)
                            Text("刷新")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .help("刷新 iCloud 同步数据")

                    Button(action: { store.openStorageDirectory() }) {
                        Text("打开目录")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.08))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    #endif
                }
                #if os(macOS)
                .background(WindowDragHandleView())
                #endif
                HStack(spacing: 6) {
                    Text(cloudStore.isUsingICloud ? "iCloud 云盘同步：\(cloudStore.folderDisplayName)" : "本地存储模式（可在设置中选择 iCloud 文件夹）")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    if !cloudStore.syncStatusMessage.isEmpty {
                        Text(cloudStore.syncStatusMessage)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.blue)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.top, 2)

            // 今日 & 本月汇总卡片
            HStack(spacing: 10) {
                summaryCard(title: "今日支出", value: store.todayTotal, accent: Color(red: 0.85, green: 0.62, blue: 0.0))
                summaryCard(title: "本月支出", value: store.monthTotal, accent: .primary)
            }

            // 快速记账输入区
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    TextField("支出项目（如 午饭）", text: $store.titleText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { submitExpense() }

                    TextField("金额", text: $store.amountText)
                        .textFieldStyle(.roundedBorder)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .frame(width: 78)
                        .onSubmit { submitExpense() }
                }

                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(ExpenseStore.categories, id: \.self) { cat in
                                Text(cat)
                                    .font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(store.selectedCategory == cat ? Color.yellow : Color.primary.opacity(0.08))
                                    .foregroundColor(store.selectedCategory == cat ? .black : .primary)
                                    .clipShape(Capsule())
                                    .onTapGesture { store.selectedCategory = cat }
                            }
                        }
                    }

                    Button(action: submitExpense) {
                        Text("记一笔")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.yellow)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.04))
            .cornerRadius(12)

            // 子标签切换：明细 / 反馈 / 表格
            HStack(spacing: 6) {
                tabButton(title: "明细", index: 0)
                tabButton(title: "反馈", index: 1)
                tabButton(title: "表格", index: 2)
                Spacer()
                if store.selectedTab == 2 {
                    #if os(macOS)
                    Button(action: { store.exportCSV() }) {
                        exportButtonLabel
                    }
                    .buttonStyle(.plain)
                    #else
                    ShareLink(item: store.buildCSVContent()) {
                        exportButtonLabel
                    }
                    #endif
                }
            }

            if !store.exportStatus.isEmpty {
                Text(store.exportStatus)
                    .font(.system(size: 10))
                    .foregroundColor(Color(red: 0.72, green: 0.50, blue: 0.0))
            }

            if store.selectedTab == 0 {
                detailListSection
            } else if store.selectedTab == 1 {
                feedbackSection
            } else {
                tableSection
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PlatformColor.windowBackground)
        .overlay(
            Group {
                if let deleted = store.lastDeletedRecord {
                    HStack(spacing: 8) {
                        Text(String(format: "已删除「%@」¥%.2f", deleted.title, deleted.amount))
                            .font(.system(size: 11))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Spacer()
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                store.undoDelete()
                            }
                        }) {
                            Text("撤回")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(Color.yellow)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(PlatformColor.windowBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                    )
                    .cornerRadius(10)
                    .shadow(color: Color.black.opacity(0.16), radius: 6, x: 0, y: 2)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            },
            alignment: .bottom
        )
    }

    private var exportButtonLabel: some View {
        HStack(spacing: 3) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 10, weight: .semibold))
            Text("导出 CSV")
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundColor(.black)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.yellow)
        .clipShape(Capsule())
    }

    private func tabButton(title: String, index: Int) -> some View {
        Button(action: { store.selectedTab = index }) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(store.selectedTab == index ? Color.primary.opacity(0.14) : Color.clear)
                .foregroundColor(store.selectedTab == index ? .primary : .secondary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var detailListSection: some View {
        Group {
            let breakdown = store.monthBreakdown()
            if store.records.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text("还没有支出记录，先记一笔吧")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        if !breakdown.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(breakdown, id: \.category) { item in
                                    HStack(spacing: 8) {
                                        Text(item.category)
                                            .font(.system(size: 11))
                                            .frame(width: 30, alignment: .leading)
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Capsule()
                                                    .fill(Color.primary.opacity(0.08))
                                                    .frame(height: 6)
                                                Capsule()
                                                    .fill(Color.yellow)
                                                    .frame(width: max(6, geo.size.width * CGFloat(item.ratio)), height: 6)
                                            }
                                        }
                                        .frame(height: 6)
                                        Text(String(format: "¥%.0f (%.0f%%)", item.total, item.ratio * 100))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundColor(.secondary)
                                            .frame(width: 78, alignment: .trailing)
                                    }
                                }
                            }
                            .padding(.bottom, 2)
                        }

                        VStack(spacing: 6) {
                            ForEach(store.records) { rec in
                            if store.editingRecordId == rec.id {
                                VStack(spacing: 8) {
                                    HStack(spacing: 8) {
                                        TextField("支出项目", text: $store.editingTitle)
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 12))
                                            .onSubmit { store.saveEditing() }

                                        TextField("金额", text: $store.editingAmountText)
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 12, design: .monospaced))
                                            #if os(iOS)
                                            .keyboardType(.decimalPad)
                                            #endif
                                            .frame(width: 78)
                                            .onSubmit { store.saveEditing() }
                                    }

                                    HStack(spacing: 6) {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 4) {
                                                ForEach(ExpenseStore.categories, id: \.self) { cat in
                                                    Text(cat)
                                                        .font(.system(size: 10, weight: .medium))
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 3)
                                                        .background(store.editingCategory == cat ? Color.yellow : Color.primary.opacity(0.08))
                                                        .foregroundColor(store.editingCategory == cat ? .black : .primary)
                                                        .clipShape(Capsule())
                                                        .onTapGesture { store.editingCategory = cat }
                                                }
                                            }
                                        }

                                        Button("取消") { store.cancelEditing() }
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                            .buttonStyle(.plain)

                                        Button("保存") { store.saveEditing() }
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(.black)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3)
                                            .background(Color.yellow)
                                            .clipShape(Capsule())
                                            .buttonStyle(.plain)
                                    }
                                }
                                .padding(8)
                                .background(Color.primary.opacity(0.06))
                                .cornerRadius(8)
                            } else {
                                HStack(spacing: 8) {
                                    Text(rec.category)
                                        .font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.yellow.opacity(0.22))
                                        .foregroundColor(Color(red: 0.68, green: 0.48, blue: 0.0))
                                        .clipShape(Capsule())
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(rec.title)
                                            .font(.system(size: 12, weight: .medium))
                                            .lineLimit(1)
                                        Text(dateFormatter.string(from: rec.date))
                                            .font(.system(size: 9))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Text(String(format: "-¥%.2f", rec.amount))
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    Button(action: { store.startEditing(rec) }) {
                                        Image(systemName: "pencil")
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary.opacity(0.85))
                                    }
                                    .buttonStyle(.plain)
                                    Button(action: { store.delete(id: rec.id) }) {
                                        Image(systemName: "trash")
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(0.035))
                                .cornerRadius(8)
                            }
                        }
                        }
                    }
                }
            }
        }
    }

    private var feedbackSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                feedbackCard(
                    title: "日反馈（实时）",
                    icon: "sun.max",
                    accent: Color(red: 0.85, green: 0.62, blue: 0.0),
                    body: store.dailyFeedbackText()
                )
                feedbackCard(
                    title: "月反馈（实时）",
                    icon: "calendar",
                    accent: .purple,
                    body: store.monthlyFeedbackText()
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text("自动总结归档")
                        .font(.system(size: 12, weight: .bold))
                        .padding(.top, 4)
                    Text("规则：每日 22:00 日报 · 每月 31 日（月末）月报 · 每年 1/1 年报")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    if store.reports.isEmpty {
                        Text("暂无已归档报告，到达设定时间后会自动生成。")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(store.reports) { rep in
                            let badgeColor: Color = rep.kind == "年报" ? .orange : (rep.kind == "月报" ? .purple : Color(red: 0.85, green: 0.62, blue: 0.0))
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(rep.kind)
                                        .font(.system(size: 9, weight: .bold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(badgeColor.opacity(0.15))
                                        .foregroundColor(badgeColor)
                                        .clipShape(Capsule())
                                    Text(rep.title)
                                        .font(.system(size: 11, weight: .semibold))
                                    Spacer()
                                    Button(action: { store.deleteReport(id: rep.id) }) {
                                        Image(systemName: "trash")
                                            .font(.system(size: 9))
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                Text(rep.content)
                                    .font(.system(size: 11))
                                    .foregroundColor(.primary.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .lineSpacing(2)
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.04))
                            .cornerRadius(10)
                        }
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    private func feedbackCard(title: String, icon: String, accent: Color, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(accent)
                Text(title)
                    .font(.system(size: 13, weight: .bold))
            }
            Text(body)
                .font(.system(size: 12))
                .foregroundColor(.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(accent.opacity(0.07))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(accent.opacity(0.18), lineWidth: 1)
        )
        .cornerRadius(12)
    }

    private var tableSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("日期").frame(width: 44, alignment: .leading)
                Text("项目").frame(maxWidth: .infinity, alignment: .leading)
                Text("分类").frame(width: 38, alignment: .center)
                Text("金额").frame(width: 66, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.07))

            if store.records.isEmpty {
                Spacer()
                Text("暂无明细可生成表格")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(store.records.enumerated()), id: \.element.id) { idx, rec in
                            HStack(spacing: 6) {
                                Text(shortDateFormatter.string(from: rec.date))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(width: 44, alignment: .leading)
                                Text(rec.title)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(rec.category)
                                    .font(.system(size: 10))
                                    .foregroundColor(Color(red: 0.72, green: 0.50, blue: 0.0))
                                    .frame(width: 38, alignment: .center)
                                Text(String(format: "¥%.2f", rec.amount))
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .frame(width: 66, alignment: .trailing)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(idx % 2 == 0 ? Color.clear : Color.primary.opacity(0.03))
                        }
                    }
                }
            }

            let total = store.records.reduce(0) { $0 + $1.amount }
            HStack(spacing: 6) {
                Text("合计")
                    .font(.system(size: 11, weight: .bold))
                Text("(\(store.records.count) 笔)")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Spacer()
                Text(String(format: "¥%.2f", total))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.72, green: 0.50, blue: 0.0))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.06))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .cornerRadius(10)
    }

    private func summaryCard(title: String, value: Double, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Text(String(format: "¥%.2f", value))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundColor(accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.045))
        .cornerRadius(12)
    }

    private func submitExpense() {
        let cleanTitle = store.titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            showInputHint("请输入支出项目名称")
            return
        }

        // 兼容中文标点、全角数字和货币符号（如 12。5 / ¥12.5 / １２.５）
        let halfWidth = store.amountText.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? store.amountText
        let normalized = halfWidth
            .replacingOccurrences(of: "。", with: ".")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let val = Double(normalized), val > 0 else {
            showInputHint("请输入有效数字金额（例如 12.5）")
            return
        }

        store.add(title: cleanTitle, amount: val, category: store.selectedCategory)
        store.titleText = ""
        store.amountText = ""
        store.exportStatus = ""
    }

    private func showInputHint(_ msg: String) {
        store.exportStatus = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if store.exportStatus == msg {
                store.exportStatus = ""
            }
        }
    }
}
