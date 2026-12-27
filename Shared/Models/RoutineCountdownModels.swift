import Foundation

struct RoutineCountdownItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var intervalMinutes: Int
    var startHour: Int
    var endHour: Int
    var isEnabled: Bool = true
    var remainingSeconds: Int
    var isRunning: Bool = true
    var activeHoursEnabled: Bool = true
    var nextFireDate: Date? = nil

    enum CodingKeys: String, CodingKey {
        case id, title, intervalMinutes, startHour, endHour, isEnabled, remainingSeconds, isRunning, activeHoursEnabled, nextFireDate
    }

    init(
        id: UUID = UUID(),
        title: String,
        intervalMinutes: Int,
        startHour: Int,
        endHour: Int,
        isEnabled: Bool = true,
        remainingSeconds: Int,
        isRunning: Bool = true,
        activeHoursEnabled: Bool = true,
        nextFireDate: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.intervalMinutes = intervalMinutes
        self.startHour = startHour
        self.endHour = endHour
        self.isEnabled = isEnabled
        self.remainingSeconds = remainingSeconds
        self.isRunning = isRunning
        self.activeHoursEnabled = activeHoursEnabled
        self.nextFireDate = nextFireDate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        intervalMinutes = try c.decode(Int.self, forKey: .intervalMinutes)
        startHour = try c.decode(Int.self, forKey: .startHour)
        endHour = try c.decode(Int.self, forKey: .endHour)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        remainingSeconds = try c.decode(Int.self, forKey: .remainingSeconds)
        isRunning = try c.decodeIfPresent(Bool.self, forKey: .isRunning) ?? true
        activeHoursEnabled = try c.decodeIfPresent(Bool.self, forKey: .activeHoursEnabled) ?? true
        nextFireDate = try c.decodeIfPresent(Date.self, forKey: .nextFireDate)
    }
}
