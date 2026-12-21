import Foundation

public protocol MeetingStorage: Sendable {
    func loadAll() -> [MeetingRecord]
    func upsert(_ record: MeetingRecord) throws -> [MeetingRecord]
    func delete(id: UUID) throws -> [MeetingRecord]
    func audioDirectory(for meetingID: UUID) -> URL
}

public struct MeetingStore: MeetingStorage {
    public let baseDirectory: URL
    private let store: JSONFileStore<[MeetingRecord]>

    public init(
        directory: URL = JSONFileStore<AppSettings>.defaultDirectory()
            .appendingPathComponent("Meetings", isDirectory: true)
    ) {
        self.baseDirectory = directory
        self.store = JSONFileStore(fileURL: directory.appendingPathComponent("meetings.json"))
    }

    public func loadAll() -> [MeetingRecord] {
        store.load(default: []).sorted { $0.createdAt > $1.createdAt }
    }

    public func upsert(_ record: MeetingRecord) throws -> [MeetingRecord] {
        var items = store.load(default: [])
        if let index = items.firstIndex(where: { $0.id == record.id }) {
            items[index] = record
        } else {
            items.append(record)
        }
        items.sort { $0.createdAt > $1.createdAt }
        try store.save(items)
        return items
    }

    public func delete(id: UUID) throws -> [MeetingRecord] {
        var items = store.load(default: [])
        items.removeAll { $0.id == id }
        try store.save(items)
        let folder = audioDirectory(for: id)
        if FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.removeItem(at: folder)
        }
        return items.sorted { $0.createdAt > $1.createdAt }
    }

    public func audioDirectory(for meetingID: UUID) -> URL {
        baseDirectory.appendingPathComponent(meetingID.uuidString, isDirectory: true)
    }
}
