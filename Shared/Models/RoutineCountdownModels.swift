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
}
