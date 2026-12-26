import Foundation
import EventKit

final class SystemRemindersSync {
    static let shared = SystemRemindersSync()
    let store = EKEventStore()
    private let listTitle = "Focused"
    private(set) var isAuthorized = false

    func requestAccess(completion: @escaping (Bool) -> Void) {
        let handle: (Bool) -> Void = { granted in
            DispatchQueue.main.async {
                self.isAuthorized = granted
                completion(granted)
            }
        }
        if #available(macOS 14.0, iOS 17.0, *) {
            store.requestFullAccessToReminders { granted, _ in handle(granted) }
        } else {
            store.requestAccess(to: .reminder) { granted, _ in handle(granted) }
        }
    }

    private func targetCalendar() -> EKCalendar? {
        if let existing = store.calendars(for: .reminder).first(where: { $0.title == listTitle }) {
            return existing
        }
        return store.defaultCalendarForNewReminders()
    }

    func fetchIncomplete(completion: @escaping ([EKReminder]) -> Void) {
        guard isAuthorized else { completion([]); return }
        guard let cal = targetCalendar() else { completion([]); return }
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: [cal]
        )
        store.fetchReminders(matching: predicate) { rems in
            DispatchQueue.main.async { completion(rems ?? []) }
        }
    }

    func upsertReminder(
        title: String,
        dueDate: Date,
        repeatRule: AppleReminderRepeat,
        existingId: String?
    ) -> String? {
        guard isAuthorized, let cal = targetCalendar() else { return nil }
        let rem: EKReminder
        if let id = existingId, let found = store.calendarItem(withIdentifier: id) as? EKReminder {
            rem = found
        } else {
            rem = EKReminder(eventStore: store)
            rem.calendar = cal
        }
        rem.title = title
        rem.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: dueDate)
        rem.recurrenceRules = nil
        switch repeatRule {
        case .daily:
            rem.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil))
        case .weekly:
            rem.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil))
        case .monthly:
            rem.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil))
        case .none:
            break
        }
        try? store.save(rem, commit: true)
        return rem.calendarItemIdentifier
    }

    func setCompleted(identifier: String?, completed: Bool) {
        guard isAuthorized, let id = identifier,
              let rem = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        rem.isCompleted = completed
        try? store.save(rem, commit: true)
    }

    func removeReminder(identifier: String?) {
        guard isAuthorized, let id = identifier,
              let rem = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        try? store.remove(rem, commit: true)
    }
}
