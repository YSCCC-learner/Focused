import Foundation

struct NoteList: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var items: [String]

    init(id: String = UUID().uuidString, title: String, items: [String] = []) {
        self.id = id
        self.title = title
        self.items = items
    }
}

struct CompletedTodoItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var listTitle: String
    var item: String
    var completedDate: Date
}

struct TodoStoreSnapshot: Codable {
    var lists: [NoteList]
    var completedKeys: [String]
    var completedRecords: [CompletedTodoItem]
    var pinnedKeys: [String]? = nil
    var updatedAt: Date = Date()
}
