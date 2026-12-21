import Foundation

public struct JSONFileStore<Value: Codable & Sendable>: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func defaultDirectory() -> URL {
        directory(fromEnvironment: ProcessInfo.processInfo.environment)
    }

    public static func directory(fromEnvironment environment: [String: String]) -> URL {
        if let raw = environment["GISPR_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Gispr", isDirectory: true)
    }

    public func load(default defaultValue: Value) -> Value {
        guard let data = try? Data(contentsOf: fileURL) else {
            return defaultValue
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(Value.self, from: data)) ?? defaultValue
    }

    public func save(_ value: Value) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        try data.write(to: fileURL, options: .atomic)
    }
}

public protocol SettingsStorage: Sendable {
    func load() -> AppSettings
    func save(_ settings: AppSettings) throws
}

public struct SettingsStore: SettingsStorage {
    private let store: JSONFileStore<AppSettings>

    public init(directory: URL = JSONFileStore<AppSettings>.defaultDirectory()) {
        self.store = JSONFileStore(fileURL: directory.appendingPathComponent("settings.json"))
    }

    public func load() -> AppSettings {
        store.load(default: AppSettings())
    }

    public func save(_ settings: AppSettings) throws {
        try store.save(settings)
    }
}

public protocol HistoryStorage: Sendable {
    func load() -> [HistoryEntry]
    func append(_ entry: HistoryEntry, maxEntries: Int) throws -> [HistoryEntry]
    func delete(id: UUID) throws -> [HistoryEntry]
    func clear() throws
}

public struct HistoryStore: HistoryStorage {
    private let store: JSONFileStore<[HistoryEntry]>

    public init(directory: URL = JSONFileStore<[HistoryEntry]>.defaultDirectory()) {
        self.store = JSONFileStore(fileURL: directory.appendingPathComponent("history.json"))
    }

    public func load() -> [HistoryEntry] {
        store.load(default: [])
    }

    public func append(_ entry: HistoryEntry, maxEntries: Int) throws -> [HistoryEntry] {
        var entries = load()
        entries.insert(entry, at: 0)
        let cap = max(1, maxEntries)
        if entries.count > cap {
            entries = Array(entries.prefix(cap))
        }
        try store.save(entries)
        return entries
    }

    public func delete(id: UUID) throws -> [HistoryEntry] {
        var entries = load()
        entries.removeAll { $0.id == id }
        try store.save(entries)
        return entries
    }

    public func clear() throws {
        try store.save([])
    }
}
