import Foundation

struct UpcomingSet: Codable, Hashable {
    let key: String
    let exercise: String
    let number: Int
    let reps: Int?
    let seconds: Int?
    let load: String?

    var target: String {
        let value: String
        if let seconds { value = seconds > 0 ? "\(seconds)s" : "Timed" }
        else { value = reps.map { "\($0) reps" } ?? "Reps" }
        return ["Set \(number)", value, load].compactMap { $0 }.joined(separator: " · ")
    }
}

#if !REST_WIDGET
extension Workout {
    var upcomingSet: UpcomingSet? {
        guard let index = sets.firstIndex(where: { !$0.completed }) else { return nil }
        let row = sets[index]
        var start = index
        while start > 0, sets[start].continuesCard(after: sets[start - 1]) {
            start -= 1
        }
        return .init(key: "\(id)/\(index)/\(row.exercise)", exercise: row.exercise, number: index - start + 1,
                     reps: row.reps, seconds: row.durationSeconds,
                     load: row.weight.map { "\($0.formatted()) \(row.unit)" })
    }
}
#endif

#if os(iOS)
import ActivityKit
import AppIntents

struct RestAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let next: UpcomingSet
        let rest: ClosedRange<Date>?
    }
}

// LiveActivityIntent executes in the app process, including when the app is suspended.
struct LogSetIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Log set"
    static var openAppWhenRun: Bool { true }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Upcoming set") var key: String

    init() {}
    init(key: String) { self.key = key }

    @MainActor func perform() async throws -> some IntentResult {
        #if !REST_WIDGET
        RestTimer.shared.logRequest = key
        #endif
        return .result()
    }
}
#endif
