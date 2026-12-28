import Foundation
import Combine
#if os(macOS)
import AppKit
#endif

extension Notification.Name {
    static let iCloudStoreDidChange = Notification.Name("FocusedICloudStoreDidChange")
}

/// 跨平台 JSON 存储服务：
/// 支持用户手动选定「iCloud 云盘」中的任意公共文件夹（通过 Security-Scoped Bookmark 记住权限），
/// 无需付费 Apple Developer 账号即可实现 Mac ↔ iPhone 免费双向同步；未选择时默认使用本地 Documents。
final class ICloudJSONStore: ObservableObject {
    static let shared = ICloudJSONStore()

    @Published private(set) var isUsingSharedFolder: Bool = false
    @Published private(set) var baseDirectoryURL: URL
    @Published private(set) var folderDisplayName: String = "本地默认目录"
    @Published var syncStatusMessage: String = ""
    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var lastRefreshedAt: Date? = nil
    @Published private(set) var hasPendingLocalWriteError: Bool = false

    /// 兼容旧属性名
    var isUsingICloud: Bool { isUsingSharedFolder }

    private let fileManager = FileManager.default
    private let bookmarkKey = "FocusedSharedSyncFolderBookmarkV1"
    private let ioQueue = DispatchQueue(label: "com.focused.icloud.jsonstore", qos: .utility)
    private var activeScopedURL: URL?
    private var pollTimer: Timer?
    private var lastKnownModDates: [String: Date] = [:]

    private init() {
        let localDocs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.baseDirectoryURL = localDocs
        restoreSavedFolderBookmark()
        startPollingForRemoteChanges()
    }

    deinit {
        pollTimer?.invalidate()
        activeScopedURL?.stopAccessingSecurityScopedResource()
    }

    var storageDescription: String {
        if isUsingSharedFolder {
            return "已连接同步文件夹：\(folderDisplayName)"
        }
        return "本地存储（尚未选择 iCloud 云盘同步文件夹）"
    }

    // MARK: - 选择与持久化同步文件夹（Security-Scoped Bookmark）

    #if os(macOS)
    func chooseSyncFolderOnMac() {
        let panel = NSOpenPanel()
        panel.title = "选择 iCloud 云盘同步文件夹（建议在 iCloud 云盘新建 FocusedData）"
        panel.message = "在 Mac 和 iPhone 上选择 iCloud 云盘里的同一个文件夹，即可免费自动同步"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        // 默认定位到 iCloud 云盘目录（如果存在）
        let iCloudDrivePath = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if fileManager.fileExists(atPath: iCloudDrivePath) {
            panel.directoryURL = URL(fileURLWithPath: iCloudDrivePath, isDirectory: true)
        }

        if panel.runModal() == .OK, let url = panel.url {
            applySelectedSyncFolder(url)
        }
    }

    func openCurrentDirectoryOnMac() {
        ensureDirectoryExists(baseDirectoryURL)
        NSWorkspace.shared.open(baseDirectoryURL)
    }
    #endif

    /// iOS（.fileImporter）和 macOS（NSOpenPanel）选定目录后统一入口
    func applySelectedSyncFolder(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        guard accessed else {
            DispatchQueue.main.async {
                self.syncStatusMessage = "无法获取文件夹读写权限，请重新选择"
            }
            return
        }
        do {
            #if os(macOS)
            let bookmark = try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            #else
            // iOS 不能使用 .minimalBookmark，否则会剥离文件提供程序（iCloud Drive）的跨重启授权令牌
            let bookmark = try url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            #endif
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)

            activeScopedURL?.stopAccessingSecurityScopedResource()
            activeScopedURL = url

            let hasExistingData = folderAlreadyHasFocusedData(url)
            let previousBase = self.baseDirectoryURL
            let hadWriteError = self.hasPendingLocalWriteError

            DispatchQueue.main.async {
                self.baseDirectoryURL = url
                self.folderDisplayName = url.lastPathComponent
                self.isUsingSharedFolder = true
                self.hasPendingLocalWriteError = false
                self.syncStatusMessage = hasExistingData
                    ? (hadWriteError ? "已重新授权「\(url.lastPathComponent)」，正在拉取云端数据" : "已连接「\(url.lastPathComponent)」，正在拉取云端数据")
                    : "已连接「\(url.lastPathComponent)」，已同步当前数据"

                if hasExistingData {
                    self.refreshNow()
                } else {
                    self.migrateLocalDataIfNeeded(from: previousBase, to: url)
                    self.refreshNow()
                }

                DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
                    if self?.syncStatusMessage.hasPrefix("已连接") == true || self?.syncStatusMessage.hasPrefix("已重新授权") == true {
                        self?.syncStatusMessage = ""
                    }
                }
            }
        } catch {
            url.stopAccessingSecurityScopedResource()
            DispatchQueue.main.async {
                self.syncStatusMessage = "授权文件夹失败：\(error.localizedDescription)"
            }
        }
    }

    func resetToLocalDefault() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        activeScopedURL?.stopAccessingSecurityScopedResource()
        activeScopedURL = nil
        let localDocs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        DispatchQueue.main.async {
            self.baseDirectoryURL = localDocs
            self.folderDisplayName = "本地默认目录"
            self.isUsingSharedFolder = false
            self.syncStatusMessage = "已恢复为本地存储"
            NotificationCenter.default.post(name: .iCloudStoreDidChange, object: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.syncStatusMessage = ""
            }
        }
    }

    private func restoreSavedFolderBookmark() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var isStale = false
        do {
            #if os(macOS)
            let url = try URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            #else
            let url = try URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            #endif

            let accessed = url.startAccessingSecurityScopedResource()
            guard accessed else {
                isUsingSharedFolder = false
                folderDisplayName = "授权已失效"
                syncStatusMessage = "iCloud 文件夹授权已失效，请重新选择"
                return
            }

            activeScopedURL = url
            baseDirectoryURL = url
            folderDisplayName = url.lastPathComponent
            isUsingSharedFolder = true

            if isStale {
                #if os(macOS)
                if let refreshed = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                    UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
                }
                #else
                if let refreshed = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                    UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
                }
                #endif
            }
        } catch {
            // Bookmark 失效时回退到本地目录并明确提示重新授权
            isUsingSharedFolder = false
            folderDisplayName = "授权已失效"
            syncStatusMessage = "iCloud 文件夹授权已失效，请重新选择"
        }
    }

    private func folderAlreadyHasFocusedData(_ url: URL) -> Bool {
        let pairs = [
            ("FocusedTodos", "todos.json"),
            ("FocusedExpenses", "expenses.json"),
            ("FocusedRoutine", "routines.json"),
            ("FocusedReminders", "reminders.json")
        ]
        for (sub, file) in pairs {
            let dir = url.appendingPathComponent(sub, isDirectory: true)
            let normal = dir.appendingPathComponent(file)
            let placeholder = dir.appendingPathComponent(".\(file).icloud")
            if fileManager.fileExists(atPath: normal.path) || fileManager.fileExists(atPath: placeholder.path) {
                return true
            }
        }
        return false
    }

    private func migrateLocalDataIfNeeded(from oldBase: URL, to newBase: URL) {
        guard oldBase.standardizedFileURL != newBase.standardizedFileURL else { return }
        let subdirs = ["FocusedTodos", "FocusedReminders", "FocusedExpenses", "FocusedRoutine"]
        for sub in subdirs {
            let srcDir = oldBase.appendingPathComponent(sub, isDirectory: true)
            let dstDir = newBase.appendingPathComponent(sub, isDirectory: true)
            guard fileManager.fileExists(atPath: srcDir.path) else { continue }
            ensureDirectoryExists(dstDir)
            if let files = try? fileManager.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: nil) {
                for file in files {
                    let dstFile = dstDir.appendingPathComponent(file.lastPathComponent)
                    if !fileManager.fileExists(atPath: dstFile.path) {
                        try? fileManager.copyItem(at: file, to: dstFile)
                    }
                }
            }
        }
    }

    // MARK: - 路径与读写

    func directoryURL(subdirectory: String) -> URL {
        let dir = baseDirectoryURL.appendingPathComponent(subdirectory, isDirectory: true)
        ensureDirectoryExists(dir)
        return dir
    }

    func fileURL(subdirectory: String, fileName: String) -> URL {
        directoryURL(subdirectory: subdirectory).appendingPathComponent(fileName)
    }

    private func ensureDirectoryExists(_ url: URL) {
        if !fileManager.fileExists(atPath: url.path) {
            try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    func save<T: Encodable>(_ value: T, subdirectory: String, fileName: String) {
        let targetURL = fileURL(subdirectory: subdirectory, fileName: fileName)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }

        ioQueue.async { [weak self] in
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordError: NSError?
            var writeError: Error?
            coordinator.coordinate(writingItemAt: targetURL, options: .forReplacing, error: &coordError) { url in
                do {
                    try data.write(to: url, options: .atomic)
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                       let mod = attrs[.modificationDate] as? Date {
                        self?.lastKnownModDates[url.path] = mod
                    }
                } catch {
                    writeError = error
                }
            }
            if let err = writeError ?? coordError {
                DispatchQueue.main.async {
                    self?.hasPendingLocalWriteError = true
                    self?.syncStatusMessage = "云盘写入失败：\(err.localizedDescription)"
                }
            } else {
                DispatchQueue.main.async {
                    if self?.hasPendingLocalWriteError == true {
                        self?.hasPendingLocalWriteError = false
                        if self?.syncStatusMessage.hasPrefix("云盘写入失败") == true {
                            self?.syncStatusMessage = ""
                        }
                    }
                }
            }
        }
    }

    func load<T: Decodable>(_ type: T.Type, subdirectory: String, fileName: String) -> T? {
        let dirURL = directoryURL(subdirectory: subdirectory)
        let targetURL = dirURL.appendingPathComponent(fileName)
        let placeholderURL = dirURL.appendingPathComponent(".\(fileName).icloud")

        // 如果文件在 iCloud Drive 还是 .icloud 占位符或未下载，主动触发下载
        if fileManager.fileExists(atPath: placeholderURL.path) {
            try? fileManager.startDownloadingUbiquitousItem(at: placeholderURL)
        }
        try? fileManager.startDownloadingUbiquitousItem(at: targetURL)
        guard fileManager.fileExists(atPath: targetURL.path) else { return nil }

        var resultData: Data?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordError: NSError?
        coordinator.coordinate(readingItemAt: targetURL, options: [], error: &coordError) { url in
            resultData = try? Data(contentsOf: url)
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let mod = attrs[.modificationDate] as? Date {
                self.lastKnownModDates[url.path] = mod
            }
        }
        guard let data = resultData else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func hasPendingCloudPlaceholder(subdirectory: String, fileName: String) -> Bool {
        let dirURL = baseDirectoryURL.appendingPathComponent(subdirectory, isDirectory: true)
        let placeholderURL = dirURL.appendingPathComponent(".\(fileName).icloud")
        if fileManager.fileExists(atPath: placeholderURL.path) {
            try? fileManager.startDownloadingUbiquitousItem(at: placeholderURL)
            return true
        }
        return false
    }

    func saveText(_ text: String, subdirectory: String, fileName: String) {
        let targetURL = fileURL(subdirectory: subdirectory, fileName: fileName)
        ioQueue.async {
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordError: NSError?
            coordinator.coordinate(writingItemAt: targetURL, options: .forReplacing, error: &coordError) { url in
                try? text.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: - 定时轮询 + 手动刷新（检测 iCloud Drive 另一端写入的变更）

    private func triggerDownloadsInSharedFolder() {
        let subdirs = ["FocusedTodos", "FocusedReminders", "FocusedExpenses", "FocusedRoutine"]
        for sub in subdirs {
            let dir = baseDirectoryURL.appendingPathComponent(sub, isDirectory: true)
            if let items = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for item in items {
                    if item.pathExtension == "icloud" || item.pathExtension == "json" {
                        try? fileManager.startDownloadingUbiquitousItem(at: item)
                    }
                }
            }
        }
    }

    func refreshNow(showFeedback: Bool = false) {
        DispatchQueue.main.async {
            self.isRefreshing = true
        }
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            self.triggerDownloadsInSharedFolder()
            for url in self.watchedFileURLs() {
                try? self.fileManager.startDownloadingUbiquitousItem(at: url)
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .iCloudStoreDidChange, object: nil)
                let now = Date()
                self.lastRefreshedAt = now
                if showFeedback {
                    let df = DateFormatter()
                    df.dateFormat = "HH:mm:ss"
                    self.syncStatusMessage = "已刷新 · \(df.string(from: now))"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                        if self?.syncStatusMessage.hasPrefix("已刷新") == true {
                            self?.syncStatusMessage = ""
                        }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                    self?.isRefreshing = false
                }
            }
        }
    }

    private func startPollingForRemoteChanges() {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: 8.0, repeats: true) { [weak self] _ in
            self?.checkRemoteModifications()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func watchedFileURLs() -> [URL] {
        [
            baseDirectoryURL.appendingPathComponent("FocusedTodos/todos.json"),
            baseDirectoryURL.appendingPathComponent("FocusedReminders/reminders.json"),
            baseDirectoryURL.appendingPathComponent("FocusedReminders/archive.json"),
            baseDirectoryURL.appendingPathComponent("FocusedExpenses/expenses.json"),
            baseDirectoryURL.appendingPathComponent("FocusedExpenses/reports.json"),
            baseDirectoryURL.appendingPathComponent("FocusedRoutine/routines.json")
        ]
    }

    private func checkRemoteModifications() {
        guard isUsingSharedFolder else { return }
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            self.triggerDownloadsInSharedFolder()
            var changed = false
            for url in self.watchedFileURLs() {
                try? self.fileManager.startDownloadingUbiquitousItem(at: url)
                guard let attrs = try? self.fileManager.attributesOfItem(atPath: url.path),
                      let mod = attrs[.modificationDate] as? Date else { continue }
                if let prev = self.lastKnownModDates[url.path] {
                    if mod > prev.addingTimeInterval(0.5) {
                        self.lastKnownModDates[url.path] = mod
                        changed = true
                    }
                } else {
                    self.lastKnownModDates[url.path] = mod
                    changed = true
                }
            }
            if changed {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .iCloudStoreDidChange, object: nil)
                }
            }
        }
    }
}
