import Foundation
import Mobile
import Security
import SwiftUI

// Keep synchronous Go calls and JSON decoding away from SwiftUI's main actor.
private actor Database {
    private var engine: MobileEngine?
    private func open() throws -> MobileEngine {
        if let engine { return engine }
        let fm = FileManager.default
        let dir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let file = dir.appendingPathComponent("kinisi.db")
        if !fm.fileExists(atPath: file.path), let seed = Bundle.main.url(forResource: "Trial", withExtension: "db") {
            try Data(contentsOf: seed).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        var error: NSError?
        guard let db = MobileOpen(file.path, &error) else {
            throw error ?? CocoaError(.fileReadUnknown) as NSError
        }
        engine = db
        return db
    }

    func request(_ method: String, _ path: String, _ value: (any Encodable)? = nil) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        var body = ""
        if let value { body = String(decoding: try encoder.encode(value), as: UTF8.self) }
        var failure: NSError?
        let result = try open().request(method, path: "/api/" + path, body: body, error: &failure)
        if let failure { throw failure }
        return Data(result.utf8)
    }

    func read<T: Decodable>(_ route: String, as: T.Type, method: String = "GET", value: (any Encodable)? = nil) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let data = try request(method, route, value)
        do { return try decoder.decode(T.self, from: data) }
        catch { throw NSError(domain: "Kinisi", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not read \(route.split(separator: "?").first ?? "data"). \(error)"]) }
    }

    func sync(key: String) async throws {
        let db = try open()
        // Engine.Sync is independently synchronized. Reads and edits stay available during downloads.
        try await Task.detached(priority: .utility) { try db.sync(key) }.value
    }

    func export() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("Kinisi.db")
        try open().export(target.path)
        return target
    }
}

enum Credentials {
    static var query: [String:Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Bundle.main.bundleIdentifier ?? "Kinisi", kSecAttrAccount as String:"Garmin"]
    }
    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }
    static func save(_ key: String) throws {
        let q = query as CFDictionary
        var status: OSStatus
        if key.isEmpty {
            status = SecItemDelete(q)
            if status == errSecItemNotFound { return }
        } else {
            let attrs = [kSecValueData as String: Data(key.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [String:Any]
            status = SecItemUpdate(q, attrs as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(attrs) { _,v in v } as CFDictionary, nil)
            }
        }
        if status != errSecSuccess { throw NSError(domain:NSOSStatusErrorDomain,code:Int(status)) }
    }
}

@MainActor final class KinisiStore: ObservableObject {
    private let db = Database()
    @Published var sheet: Sheet?
    @Published private(set) var workouts: [Workout] = []
    @Published private(set) var activities: [Activity] = []
    @Published private(set) var exercises: [Exercise] = []
    @Published private(set) var suggestions: [Suggestion] = []
    @Published private(set) var plans: [Plan] = []
    @Published private(set) var food: [Food] = []
    @Published var error: String?
    @Published var syncMessage = ""
    @Published var syncing = false
    @Published var ready = false
    private var generation = 0
    private var lastAttempt = Date.distantPast
    func present(_ item: Sheet) { sheet = item }
    func reload() async {
        generation += 1
        let ticket = generation
        let range = "?from=1900-01-01&to=2200-01-01"
        do {
            if exercises.isEmpty { exercises = try await db.read("exercises", as: Catalog.self).exercises }
            let w = try await db.read("workouts"+range, as:[Workout].self)
            let a = try await db.read("activities"+range, as:[Activity].self)
            let p = try await db.read("plans"+range, as:[Plan].self)
            let f = try await db.read("food"+range, as:[Food].self)
            let s = try await db.read("forecast?from="+Day.key(), as:[Suggestion].self)
            guard generation == ticket else { return }
            workouts = w; activities = a; plans = p; food = f; suggestions = s
            ready = true
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func refresh(force: Bool = true) async {
        await reload()
        guard !syncing, ready, force || Date().timeIntervalSince(lastAttempt) > 300,
              let key = Credentials.load(), !key.isEmpty else { return }
        syncing = true
        lastAttempt = Date()
        defer { syncing = false }
        do {
            try await db.sync(key:key)
            syncMessage = "Synced " + Date().formatted(date:.abbreviated,time:.shortened)
            await reload()
        } catch {
            syncMessage = "Garmin sync failed. " + error.localizedDescription
        }
    }

    func save(_ workout: Workout) async throws -> Workout {
        let saved = try await db.read(workout.id == 0 ? "workouts" : "workouts/\(workout.id)", as: Workout.self, method: workout.id == 0 ? "POST" : "PUT", value: workout)
        await reload()
        return saved
    }
    func delete(_ id: Int64) async throws { try await write("DELETE","workouts/\(id)") }
    func write(_ method: String, _ route: String, _ value: (any Encodable)? = nil) async throws {
        _ = try await db.request(method,route,value)
        await reload()
    }
    func export() async throws -> URL { try await db.export() }
}
