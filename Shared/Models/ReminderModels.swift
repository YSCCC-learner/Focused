import Foundation

enum AppleReminderRepeat: String, Codable, CaseIterable, Identifiable {
    case none = "永不"
    case daily = "每天"
    case weekly = "每周"
    case monthly = "每月"

    var id: String { rawValue }
}

struct AppleReminderItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var dueDate: Date
    var hasTime: Bool = true
    var repeatRule: AppleReminderRepeat = .none
    var isCompleted: Bool = false
    var notifiedDateKey: String = ""
    var ekIdentifier: String? = nil
}

struct ArchivedReminderItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var dueDate: Date
    var repeatRule: AppleReminderRepeat = .none
    var completedAt: Date
    var ekIdentifier: String? = nil
}
