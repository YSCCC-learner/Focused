import Foundation

struct ExpenseRecord: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var amount: Double
    var category: String
    var date: Date = Date()
}

struct ExpenseReport: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var kind: String        // "日报" / "月报" / "年报"
    var periodKey: String   // 防重复键，如 daily-2026-12-24
    var title: String
    var content: String
    var createdAt: Date = Date()
}
