import Foundation
import SwiftData

struct Catalog: Codable, Equatable {
    var products: [Product] = []
    var roots: [String] = []
    var ignored: [String] = []
}

@Model
final class LibraryRecord {
    @Attribute(.unique) var key: String
    var payload: Data
    init(key: String, payload: Data) {
        self.key = key
        self.payload = payload
    }
}

// One atomic catalog revision, including app/workspace relationships. No CloudKit.
@MainActor
final class Database {
    private let context: ModelContext
    private let container: ModelContainer
    init(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let config = ModelConfiguration(url: folder.appendingPathComponent("Library.store"), cloudKitDatabase: .none)
        container = try ModelContainer(for: LibraryRecord.self, configurations: config)
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    func load() throws -> Catalog {
        guard let saved = try context.fetch(FetchDescriptor<LibraryRecord>()).first else { return Catalog() }
        return try JSONDecoder().decode(Catalog.self, from: saved.payload)
    }

    func write(_ catalog: Catalog) throws {
        let data = try JSONEncoder().encode(catalog)
        do {
            if let record = try context.fetch(FetchDescriptor<LibraryRecord>()).first {
                record.payload = data
            } else {
                context.insert(LibraryRecord(key: "catalog.v1", payload: data))
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}
