import Foundation
import Observation

@MainActor @Observable final class ActivitySync {
    private struct Status: Codable {
        let connection: String
        var success: Date?
        var failure: String?
    }

    private let defaults: UserDefaults
    private let storageKey = "activitySyncStatus"
    private var status: Status?
    private var lastAttempt = Date.distantPast
    private var active: Task<String, Never>?
    var running: Bool { active != nil }
    var lastSuccess: Date? { status?.success }
    var message: String? { status?.failure }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey) {
            status = try? JSONDecoder().decode(Status.self, from: data)
        }
    }

    func connect(_ id: String?) {
        guard status?.connection != id else { return }
        active?.cancel()
        lastAttempt = .distantPast
        status = id.map { Status(connection: $0) }
        persist()
    }

    // A locked Keychain throws. Preserve the connection and request a retry.
    func updateSchedule(readID: () throws -> String?, schedule: (Date?) -> Void) {
        do {
            let id = try readID()
            connect(id)
            guard id != nil else { return schedule(nil) }
        } catch {
            // Retry when the device may be unlocked.
        }
        schedule(Date(timeIntervalSinceNow: 1800))
    }

    private func persist() {
        defaults.set(status.flatMap { try? JSONEncoder().encode($0) }, forKey: storageKey)
    }

    func run(force: Bool, importActivities: @escaping () async -> String) async -> Bool {
        guard !Task.isCancelled, !running, let id = status?.connection,
              force || Date().timeIntervalSince(lastAttempt) > 300 else { return false }
        lastAttempt = Date()
        let task = Task { await importActivities() }
        active = task
        defer { active = nil }
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard status?.connection == id else { return false }
        if Task.isCancelled || task.isCancelled || result == "cancelled" {
            lastAttempt = .distantPast
            return false
        }
        switch result {
        case "success":
            status?.success = Date()
            status?.failure = nil
        case "network":
            status?.failure = "Check your internet connection, then tap Sync now."
        case "credentials":
            status?.failure = "Check activity permissions and sign in again or replace your Garmin key."
        default:
            status?.failure = "Sync failed. Try Sync now later."
        }
        persist()
        return result == "success"
    }
}

// Expiration must acknowledge the delivery even if a provider is still
// unwinding. The import stays single-flight until the worker exits.
@MainActor final class RefreshDelivery {
    private var completion: ((Bool) -> Void)?
    private var worker: Task<Void, Never>?

    init(operation: @escaping () async -> Bool, completion: @escaping (Bool) -> Void) {
        self.completion = completion
        worker = Task {
            guard !Task.isCancelled else { return }
            finish(await operation())
        }
    }

    func expire() {
        worker?.cancel()
        finish(false)
    }

    private func finish(_ success: Bool) {
        let callback = completion
        completion = nil
        worker = nil
        callback?(success)
    }
}
