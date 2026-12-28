import Foundation
import BackgroundTasks
import Mobile
import Security
import SwiftUI

// Keep synchronous Go calls and JSON decoding away from SwiftUI's main actor.
private actor Database {
    private var engine: MobileEngine?
    var isOpen: Bool { engine != nil }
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

    func sync(provider: String, key: String) async -> String {
        guard let request = try? open().newRefresh() else { return "failed" }
        return await withTaskCancellationHandler {
            await Task.detached(priority: .utility) { request.run(provider, key: key) }.value
        } onCancel: {
            request.cancel()
        }
    }

    func stageRestore(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let db = try open()
        var coordinationError: NSError?
        var failure: NSError?
        var preview = ""
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
            preview = db.stageRestore(file.path, error: &failure)
        }
        if let error = coordinationError ?? failure { throw error }
        return preview
    }

    func cancelRestore() { engine?.cancelRestore() }

    func restore() throws -> URL {
        let recovery = URL.applicationSupportDirectory.appendingPathComponent("Kinisi-before-\(UUID().uuidString).db")
        try open().restore(recovery.path)
        return recovery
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
    @MainActor static let session = TokenSession()
    // Reuse the original Keychain slot so each profile can hold only one connection.
    static func query(_ account: String) -> [String:Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Bundle.main.bundleIdentifier ?? "Kinisi", kSecAttrAccount as String:account]
    }
    static func load() -> Connection? { try? read() }

    static func read() throws -> Connection? {
        guard let data = try readData(account: "Garmin") else { return nil }
        return Connection.decode(data)
    }
    static func readData(account: String) throws -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = value as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(result))
        }
        return data
    }
    @MainActor static func replace(_ connection: Connection) throws {
        var next = connection
        next.identifier = UUID().uuidString
        try write(next.encoded())
        session.invalidate()
    }
    @MainActor
    static func save(_ key: String, provider: String) throws {
        guard Connection.providers.contains(provider), key.rangeOfCharacter(from: .newlines) == nil else {
            throw NSError(domain:NSOSStatusErrorDomain, code:Int(errSecParam))
        }
        try write(key.isEmpty ? nil : Connection(provider: provider, key: key, identifier: UUID().uuidString).encoded())
        session.invalidate()
    }
    static func write(_ data: Data?, account: String = "Garmin") throws {
        let query = query(account)
        let q = query as CFDictionary
        var status: OSStatus
        if data == nil {
            status = SecItemDelete(q)
            if status == errSecItemNotFound { return }
        } else {
            let attrs = [kSecValueData as String: data!, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [String:Any]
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
    @Published var imports = ImportReview([])
    var activities: [Activity] { imports.counted }
    @Published private(set) var exercises: [Exercise] = []
    @Published private(set) var suggestions: [Suggestion] = []
    @Published private(set) var routines: [Routine] = []
    @Published private(set) var plans: [Plan] = []
    @Published var error: String?
    @Published private(set) var restoring = false
    var canRestore: Bool { loadState.allowsRestore && !syncing && !startingWorkout && activeWorkout == nil }

    func stageRestore(_ url: URL) async throws -> String {
        guard canRestore, !restoring else { throw CocoaError(.fileLocking) }
        restoring = true
        do { return try await db.stageRestore(url) }
        catch {
            await cancelRestore()
            throw error
        }
    }

    func cancelRestore() async {
        await db.cancelRestore()
        restoring = false
    }

    func restore() async throws -> RestoreResult {
        guard restoring, canRestore else {
            await cancelRestore()
            throw CocoaError(.fileLocking)
        }
        defer { restoring = false }
        generation += 1
        let recovery = try await db.restore()
        sessions.resetAfterRestore()
        accepted.removeAll()
        clearGuidance()
        workouts = []
        imports = ImportReview([])
        routines = []
        plans = []
        suggestions = []
        loadState = .opening
        await reload()
        return loadState.restoreResult(recovery: recovery)
    }

    @Published private var loadState = TrainingLoadState.opening
    var ready: Bool { loadState == .ready }
    let activitySync = ActivitySync()
    var syncing: Bool { activitySync.running }
    @Published private(set) var startingWorkout = false
    @Published private(set) var sessions = WorkoutSessions(defaults: .standard) { RestTimer.shared.finish() }
    private var accepted: [Int64: Suggestion] = [:]
    private var checkedForResume = false
    private var generation = 0
    private let refreshID = Bundle.main.bundleIdentifier! + ".activities"
    func present(_ item: Sheet) { sheet = item }

    var activeWorkout: Workout? {
        sessions.active(in: workouts)
    }

    func acceptedSuggestion(for id: Int64) -> Suggestion? { accepted[id] }

    // Keep the original guidance separate from edited set values.
    private let guidanceURL = URL.applicationSupportDirectory.appendingPathComponent("active-guidance.json")
    init() {
        if sessions.activeID > 0, let data = try? Data(contentsOf: guidanceURL),
           let cached = try? JSONDecoder().decode([Int64: Suggestion].self, from: data),
           let source = cached[sessions.activeID] {
            accepted[sessions.activeID] = source
        }
    }

    // A deliberate close leaves the Resume action
    // available but a relaunch after an interruption reopens the editor itself.
    func track(_ workout: Workout) {
        let previous = sessions.activeID
        guard sessions.track(workout) else {
            if previous == workout.id { clearGuidance() }
            return
        }
        if previous != workout.id {
            if let source = accepted[workout.id], let data = try? JSONEncoder().encode([workout.id: source]) {
                try? data.write(to: guidanceURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } else {
                try? FileManager.default.removeItem(at: guidanceURL)
            }
        }
        RestTimer.shared.show(workout)
    }

    func closeEditor(_ id: Int64) { sessions.closeEditor(id) }

    func finish(_ workout: Workout) {
        sessions.finish(workout)
        clearGuidance()
    }

    private func clearGuidance() {
        guard sessions.activeID == 0 else { return }
        try? FileManager.default.removeItem(at: guidanceURL)
    }

    func start(_ suggestion: Suggestion) async {
        guard !restoring, !startingWorkout, sheet == nil else { return }
        if let activeWorkout { present(.workout(activeWorkout)); return }
        // WeeklyPlan can shift the date and explanation around a long run.
        guard suggestions.contains(where: { $0.title == suggestion.title && $0.exercises == suggestion.exercises }) else {
            error = "The forecast has changed. Review the latest suggestion."
            return
        }
        startingWorkout = true
        defer { startingWorkout = false }
        var sets = suggestion.exercises.flatMap(\.sets)
        for index in sets.indices { sets[index].completed = false }
        do {
            let workout = Workout(date: Day.key(), title: suggestion.title, sets: sets)
            let saved = try await save(workout, accepting: suggestion)
            if sheet == nil { present(.workout(saved)) }
        } catch { self.error = error.localizedDescription }
    }
    func nextLift(_ exercise: String) async throws -> Recommendation {
        let query = exercise.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return try await db.read("progression?from=" + Day.key() + "&exercise=" + query, as: Recommendation.self)
    }

    func reload() async {
        generation += 1
        let ticket = generation
        let range = "?from=1900-01-01&to=2200-01-01"
        do {
            if exercises.isEmpty { exercises = try await db.read("exercises", as: Catalog.self).exercises }
            let w = try await db.read("workouts"+range, as:[Workout].self)
            let a = try await db.read("activities"+range, as:[Activity].self)
            let library = try await db.read("routines", as: [Routine].self)
            let p = try await db.read("plans"+range, as:[Plan].self)
            let s = try await db.read("forecast?from="+Day.key(), as:[Suggestion].self)
            guard generation == ticket else { return }
            loadState = .ready
            let schedule = TrainingSchedule(activities: a, plans: p)
            workouts = w; imports = ImportReview(schedule.activities); plans = schedule.plans; suggestions = s
            routines = library
            error = nil
            if !checkedForResume {
                checkedForResume = true
                if let activeWorkout = sessions.restoreEditor(in: workouts), sheet == nil {
                    present(.workout(activeWorkout))
                }
            }
        } catch {
            let open = await db.isOpen
            guard generation == ticket else { return }
            loadState.recordFailure(engineOpen: open)
            self.error = error.localizedDescription
        }
    }

    func saveCredential(_ key: String, provider: String) throws {
        try Credentials.save(key, provider: provider)
        updateSchedule()
    }

    func updateSchedule() {
        activitySync.updateSchedule(readID: { try Credentials.read()?.id }) { date in
            guard let date else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: refreshID)
                return
            }
            let request = BGAppRefreshTaskRequest(identifier: refreshID)
            request.earliestBeginDate = date
            try? BGTaskScheduler.shared.submit(request)
        }
    }

    func registerRefresh() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshID, using: .main) { task in
            self.updateSchedule()
            let delivery = RefreshDelivery {
                await self.importActivities(force: false)
            } completion: { success in
                task.setTaskCompleted(success: success)
            }
            task.expirationHandler = { Task { @MainActor in delivery.expire() } }
        }
    }

    func refresh(force: Bool = true) async {
        guard !restoring else { return }
        await reload()
        if ready { _ = await importActivities(force: force) }
    }

    private func importActivities(force: Bool) async -> Bool {
        guard !restoring, let connection = Credentials.load() else { return false }
        activitySync.connect(connection.id)
        let success = await activitySync.run(force: force) { [db] in
            let session = Credentials.session
            let generation = session.generation
            do {
                let valid = try await session.valid(connection, save: { try Credentials.write($0.encoded()) }) { token in
                    let oauth = try OAuth()
                    return try await oauth.tokens(oauth.renew(token), previous: token)
                }
                guard !Task.isCancelled, generation == session.generation else { return "cancelled" }
                return await db.sync(provider: valid.provider, key: valid.key)
            } catch SignInError.revoked { return "credentials" }
            catch is CancellationError { return "cancelled" }
            catch is URLError { return "network" }
            catch { return "failed" }
        }
        if success && ready && !Task.isCancelled { await reload() }
        return success
    }

    func save(_ workout: Workout, accepting suggestion: Suggestion? = nil) async throws -> Workout {
        let saved = try await db.read(workout.id == 0 ? "workouts" : "workouts/\(workout.id)", as: Workout.self, method: workout.id == 0 ? "POST" : "PUT", value: workout)
        // Invalidate reads started before this write. Refresh the forecast and
        // Garmin matches once when leaving the editor, not on every keystroke.
        generation += 1
        if let source = workout.sourcePlanId { plans.removeAll { $0.id == source } }
        if let suggestion { accepted[saved.id] = suggestion }
        suggestions.removeAll { $0.date == saved.date || $0.date == suggestion?.date }
        workouts = (workouts.filter { $0.id != saved.id } + [saved]).sorted {
            ($0.date, $0.id) < ($1.date, $1.id)
        }
        track(saved)
        return saved
    }
    func delete(_ id: Int64) async throws {
        try await write("DELETE","workouts/\(id)")
        accepted.removeValue(forKey: id)
        sessions.delete(id)
        clearGuidance()
    }
    func write(_ method: String, _ route: String, _ value: (any Encodable)? = nil) async throws {
        _ = try await db.request(method,route,value)
        await reload()
    }
    func export() async throws -> URL { try await db.export() }
}
