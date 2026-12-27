// swiftc ios/Kinisi/{Models,WeeklyPlan}.swift ios/Tests/WorkoutSessionTests.swift -o /tmp/session-tests && /tmp/session-tests
import Foundation

@main
struct WorkoutSessionTests {
    static func main() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let done = LiftSet(exercise: "Bench", reps: 8, weight: 100, completed: true)
        var lift = Workout(id: 1, date: Day.key(), title: "Upper",
                           sets: [done, done, LiftSet(exercise: "Bench")])
        var stops = 0
        var sessions = WorkoutSessions(defaults: defaults) { stops += 1 }
        let plan = Plan(id: 3, date: lift.date, title: "Lower")
        precondition(sessions.track(lift))
        precondition(sessions.pendingPlan([plan], workouts: [lift], activities: []) == nil)
        sessions.finish(lift)
        precondition(sessions.spotlight(today: [lift]) == nil, "Finish restored Resume")
        precondition(stops == 1 && !defaults.bool(forKey: "editorOpen"))
        precondition(defaults.object(forKey: "activeWorkoutID") == nil)

        lift = try JSONDecoder().decode(Workout.self, from: JSONEncoder().encode(lift))
        sessions = WorkoutSessions(defaults: UserDefaults(suiteName: suite)!) { stops += 1 }
        precondition(sessions.spotlight(today: [lift]) == nil)
        precondition(sessions.pendingPlan([plan], workouts: [lift], activities: []) == plan)
        precondition(!sessions.track(lift))
        lift.sets[2].reps = 6
        precondition(!sessions.track(lift))
        precondition(lift.sets.count == 3 && lift.sets.filter(\.completed) == [done, done])

        var other = Workout(id: 2, date: lift.date, title: plan.title, sets: [LiftSet(exercise: "Squat")])
        precondition(sessions.spotlight(today: [lift, other]) == other)
        precondition(sessions.track(other))
        sessions.closeEditor(lift.id)
        precondition(stops == 1 && defaults.bool(forKey: "editorOpen"))
        sessions.closeEditor(other.id)
        precondition(stops == 2 && !defaults.bool(forKey: "editorOpen"))
        sessions = WorkoutSessions(defaults: defaults) { stops += 1 }
        precondition(!sessions.track(lift))
        sessions.closeEditor(lift.id)
        precondition(sessions.active(in: [lift, other]) == other && stops == 3)
        sessions.delete(lift.id)
        precondition(sessions.canResume(lift))
        precondition(sessions.spotlight(today: [lift, other]) == other)

        precondition(sessions.track(other))
        other.sets[0] = LiftSet(exercise: "Squat", reps: 5, weight: 120, completed: true)
        precondition(!sessions.track(other))
        precondition(stops == 4 && sessions.activeID == 0)
        precondition(sessions.spotlight(today: [other]) == nil)
        defaults.set(90, forKey: "restSeconds")
        sessions.finish(lift)
        precondition(sessions.track(Workout(id: 3, date: Day.key(), title: "Test", sets: [LiftSet(exercise: "Row")])))
        let beforeRestore = stops
        sessions.resetAfterRestore()
        precondition(stops == beforeRestore + 1 && sessions.activeID == 0 && !sessions.isFinished(lift))
        precondition(!defaults.bool(forKey: "editorOpen") && defaults.integer(forKey: "restSeconds") == 90)
        let reopened = WorkoutSessions(defaults: defaults) {}
        precondition(reopened.activeID == 0 && !reopened.isFinished(lift))
        let recovery = URL(fileURLWithPath: "/tmp/before.db")
        var failed = TrainingLoadState.opening
        failed.recordFailure(engineOpen: false)
        precondition(!failed.allowsRestore)
        failed.recordFailure(engineOpen: true)
        let result = failed.restoreResult(recovery: recovery)
        precondition(result == .reloadFailed(recovery) && result.recovery == recovery)
        precondition(failed.allowsRestore)
        precondition(TrainingLoadState.ready.restoreResult(recovery: recovery) == .loaded(recovery))
        let saturday = Day.formatter.date(from: "2026-12-26")!
        let sunday = Plan(id: 77, date: "2026-12-27", title: "Long run", kind: "run")
        let monday = Suggestion(date: "2026-12-28", title: "Upper", reason: "", exercises: [])
        let finished = Workout(id: 8, date: "2026-12-26", title: "Lower", sets: [done])
        var picks = sessions.highlights(from: saturday, workouts: [finished], plans: [sunday],
            activities: [], suggestions: [monday], routes: [:])
        precondition(picks.count == 7 && picks[0].completed)
        precondition(picks.first(where: \.hasSession)?.plan == sunday && picks[2].suggestion == monday)
        picks = sessions.highlights(from: saturday, workouts: [finished], plans: [],
            activities: [], suggestions: [monday], routes: [:])
        precondition(!picks[1].hasSession && picks.first(where: \.hasSession)?.suggestion == monday)
        picks = sessions.highlights(from: Date(), workouts: [lift], plans: [plan],
            activities: [], suggestions: [], routes: [:])
        precondition(picks.first?.workout == lift)
        let planned = Workout(id: 42, date: sunday.date, title: "Legs", sets: [LiftSet(exercise: "Squat")])
        picks = sessions.highlights(from: saturday, workouts: [planned], plans: [],
            activities: [], suggestions: [monday], routes: [:])
        precondition(picks.first(where: \.hasSession)?.workout == planned)
        print("Workout session checks passed")
    }
}
