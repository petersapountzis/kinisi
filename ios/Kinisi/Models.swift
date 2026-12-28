import Foundation
#if canImport(UIKit)
import SwiftUI

extension Color {
    private static func pair(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let n = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: 1)
        })
    }
    // Soft Space
    static let paper = pair(0xF7F8FF, 0x101426)
    static let ink = pair(0x141B38, 0xF4F6FF)
    static let muted = pair(0x505974, 0xB7C1DE)
    static let panel = pair(0xE9EDFB, 0x1C233D)
    static let iris = pair(0x354A9D, 0xAFBEFF)
    static let gold = pair(0x963F26, 0xFFB79C)
    static let sessionGlow = LinearGradient(
        colors: [pair(0xC1CFFF, 0x293B73), pair(0xD6DEFF, 0x232E59),
                 pair(0xEFF3FF, 0x20263F), pair(0xFFCEBC, 0x58333B)],
        startPoint: UnitPoint(x: 0.35, y: 0), endPoint: UnitPoint(x: 0.55, y: 1)
    )
}

#endif
enum DashboardMode: Hashable { case week, month, forecast }
enum Sheet: Identifiable {
    case copy(Plan), log(Workout)
    case workout(Workout), suggestion(Suggestion), activity(Activity), plan(Plan), routines, settings
    var id: String {
        switch self {
        case .copy: "strength-copy"
        case .log(let w): "log-\(w.id)"
        case .workout(let w): "workout-\(w.id)"
        case .suggestion(let s): "suggestion-\(s.date)"
        case .activity(let a): "activity-\(a.id)"
        case .plan(let p): "plan-\(p.id)"
        case .routines: "routines"
        case .settings: "settings"
        }
    }
}

enum Day {
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func key(_ date: Date = Date()) -> String { formatter.string(from: date) }
}

struct Workout: Codable, Equatable, Identifiable {
    var id: Int64 = 0
    var date, title: String
    var garminActivityId: Int64? = nil
    var sets: [LiftSet] = []
    var notes: String? = nil
    var sourcePlanId: Int64? = nil
}
struct LiftSet: Codable, Equatable {
    var exercise: String
    var exerciseId: String? = nil
    var reps: Int? = nil
    var weight: Double? = nil
    var unit = "lb"
    var completed = false
    var rir: Int? = nil
    var durationSeconds: Int? = nil
    var startsCard: Bool? = nil

    func continuesCard(after previous: LiftSet) -> Bool {
        startsCard != true && exercise == previous.exercise && exerciseId == previous.exerciseId
            && (durationSeconds != nil) == (previous.durationSeconds != nil)
    }
}
struct ActivityType: Codable, Equatable { var typeKey: String }
struct Activity: Codable, Equatable, Identifiable {
    var id: Int64 { activityId }
    var alternateIDs: [Int64]? = nil
    var activityId: Int64
    var activityName, startTimeLocal, notes: String
    var activityType: ActivityType
    var distance, duration, averageHR, maxHR, elevationGain: Double?
    var runComparison: String?
}
struct Plan: Codable, Equatable, Identifiable {
    var matchedActivityId: Int64?
    var runComparison: String?
    var id: Int64 = 0
    var date, title: String
    var kind = "strength", status = "planned", notes = ""
    var sets: [LiftSet] = []
}
extension Workout {
    func repeatPlan() -> Plan {
        Plan(date: Day.key(), title: title, notes: notes ?? "", sets: sets.map(\.target))
    }
}

private extension LiftSet {
    var target: LiftSet {
        LiftSet(exercise: exercise, exerciseId: exerciseId, reps: reps, weight: weight,
                unit: unit, durationSeconds: durationSeconds)
    }
}

extension Plan {
    func strengthCopy() -> Plan {
        Plan(date: Day.key(), title: title, notes: notes, sets: sets.map(\.target))
    }

    func workoutToStart(on day: String) -> Workout {
        Workout(date: day, title: title, sets: sets, notes: notes, sourcePlanId: id == 0 ? nil : id)
    }
}

struct Routine: Codable, Identifiable {
    var id: Int64 = 0
    var title, notes: String
    var sets: [LiftSet]

    init(_ workout: Workout) {
        title = workout.title
        notes = workout.notes ?? ""
        sets = workout.sets.map(\.target)
    }

    func duplicate() -> Routine {
        var copy = self
        copy.id = 0
        copy.title += " copy"
        return copy
    }

    func plan(on date: String) -> Plan {
        Plan(date: date, title: title, notes: notes, sets: sets)
    }

    func workoutToday() -> Workout {
        Workout(date: Day.key(), title: title, sets: sets, notes: notes)
    }
}

struct Muscle: Codable, Equatable { var id, name, role, group: String }
struct Exercise: Codable, Equatable, Identifiable {
    var id, name: String
    var categories, equipment: [String]
    var muscles: [Muscle]
}
struct Catalog: Decodable { var exercises: [Exercise] }
struct Suggestion: Codable, Equatable, Identifiable {
    var id: String { date }
    var date, title, reason: String
    var exercises: [Recommendation]
}
struct Recommendation: Codable, Equatable {
    var exercise, reason: String
    var sets: [LiftSet]
    var minReps, maxReps: Int
    var increment: Double
}

@MainActor
struct WorkoutSessions {
    private(set) var activeID: Int64
    private let finishRest: () -> Void
    private let defaults: UserDefaults
    private var finished: [String: String]

    init(defaults: UserDefaults, finishRest: @escaping () -> Void) {
        self.finishRest = finishRest
        activeID = Int64(defaults.integer(forKey: "activeWorkoutID"))
        self.defaults = defaults
        finished = defaults.dictionary(forKey: "finishedWorkoutDates") as? [String: String] ?? [:]
    }

    func isFinished(_ workout: Workout) -> Bool {
        finished[String(workout.id)] == workout.date
    }

    func canResume(_ workout: Workout) -> Bool {
        workout.date == Day.key() && !isFinished(workout) && workout.sets.contains { !$0.completed }
    }

    func active(in workouts: [Workout]) -> Workout? {
        workouts.first { activeID > 0 && $0.id == activeID && canResume($0) }
    }

    func restoreEditor(in workouts: [Workout]) -> Workout? {
        guard defaults.bool(forKey: "editorOpen") else { return nil }
        guard let workout = active(in: workouts) else {
            defaults.set(false, forKey: "editorOpen")
            finishRest()
            return nil
        }
        return workout
    }

    func spotlight(today: [Workout]) -> Workout? {
        active(in: today) ?? today.first(where: canResume)
    }

    mutating func track(_ workout: Workout) -> Bool {
        guard workout.id > 0 else { return false }
        guard canResume(workout) else {
            end(workout.id)
            return false
        }
        activeID = workout.id
        defaults.set(Int(activeID), forKey: "activeWorkoutID")
        defaults.set(true, forKey: "editorOpen")
        return true
    }

    func closeEditor(_ id: Int64) {
        // A completed first save can start rest without claiming the resume ID.
        guard activeID == 0 || activeID == id || !defaults.bool(forKey: "editorOpen") else { return }
        defaults.set(false, forKey: "editorOpen")
        finishRest()
    }

    private mutating func end(_ id: Int64) {
        guard activeID == id else { return }
        closeEditor(id)
        activeID = 0
        defaults.removeObject(forKey: "activeWorkoutID")
    }

    mutating func resetAfterRestore() {
        activeID = 0
        finished.removeAll()
        for key in ["activeWorkoutID", "finishedWorkoutDates", "editorOpen"] {
            defaults.removeObject(forKey: key)
        }
        finishRest()
    }

    mutating func delete(_ id: Int64) {
        finished.removeValue(forKey: String(id))
        defaults.set(finished, forKey: "finishedWorkoutDates")
        end(id)
    }

    mutating func finish(_ workout: Workout) {
        finished = finished.filter { $0.value == workout.date }
        finished[String(workout.id)] = workout.date
        defaults.set(finished, forKey: "finishedWorkoutDates")
        end(workout.id)
    }
}

enum TrainingLoadState: Equatable {
    case opening, ready, readFailed

    var allowsRestore: Bool { self != .opening }

    mutating func recordFailure(engineOpen: Bool) {
        // Keep previously loaded views available after a failed background refresh.
        if self != .ready && engineOpen { self = .readFailed }
    }

    func restoreResult(recovery: URL) -> RestoreResult {
        if self == .ready { return .loaded(recovery) }
        return .reloadFailed(recovery)
    }
}

enum RestoreResult: Equatable {
    case loaded(URL)
    case reloadFailed(URL)

    var recovery: URL {
        switch self {
        case .loaded(let url), .reloadFailed(let url): return url
        }
    }
}
