// swiftc ios/Kinisi/{Models,WeeklyPlan,RestTimer}.swift ios/Tests/RestTimerTests.swift -o /tmp/rest-tests && /tmp/rest-tests
import Foundation

@MainActor
private final class FakeAlerts: RestAlerts {
    var pending: Date?
    var allowed = false
    var prompts = 0
    func requestPermission() async -> Bool {
        prompts += 1
        return allowed
    }
    func replace(with end: Date?) { pending = end }
}

@main
struct RestTimerTests {
    @MainActor static func main() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "editorOpen")
        let alerts = FakeAlerts()
        var now = Date(timeIntervalSince1970: 10000)
        func launch() -> RestTimer {
            RestTimer(defaults: defaults, alerts: alerts, now: { now })
        }
        var timer = launch()
        timer.start()
        let end = now.addingTimeInterval(90)
        precondition(timer.deadline == end && alerts.pending == nil && alerts.prompts == 0)
        await timer.setAlerts(true)
        precondition(!timer.alertsEnabled && alerts.pending == nil && timer.deadline == end)
        alerts.allowed = true
        await timer.setAlerts(true)
        precondition(alerts.pending == end)
        timer.extend()
        precondition(alerts.pending == end.addingTimeInterval(30))
        now.addTimeInterval(10)
        timer.start()
        precondition(alerts.pending == now.addingTimeInterval(90))
        alerts.pending = nil
        timer = launch()
        precondition(alerts.pending == now.addingTimeInterval(90) && alerts.prompts == 2)
        defaults.set(1, forKey: "activeWorkoutID")
        let sessions = WorkoutSessions(defaults: defaults) { timer.finish() }
        var lift = Workout(id: 1, date: Day.key(), title: "Upper", sets: [LiftSet(exercise: "Bench")])
        precondition(sessions.restoreEditor(in: [lift]) == lift)
        precondition(alerts.pending == now.addingTimeInterval(90))

        // Relaunch after midnight with time remaining on yesterday's rest.
        lift.date = Day.key(Calendar.current.date(byAdding: .day, value: -1, to: Date())!)
        timer = launch()
        precondition(alerts.pending != nil)
        precondition(sessions.restoreEditor(in: [lift]) == nil)
        precondition(timer.deadline == nil && alerts.pending == nil)
        precondition(defaults.object(forKey: "restEnd") == nil && !defaults.bool(forKey: "editorOpen"))

        defaults.set(true, forKey: "editorOpen")
        timer.start()
        await timer.setAlerts(false)
        precondition(alerts.pending == nil && timer.deadline != nil)
        await timer.setAlerts(true)
        var haptics = 0
        timer.setActive(true)
        let foregroundEnd = timer.deadline!
        timer.extend()
        now = foregroundEnd
        timer.expire(foregroundEnd) { haptics += 1 }
        precondition(timer.deadline != nil && haptics == 0)
        now = timer.deadline!
        timer.expire(now) { haptics += 1 }
        timer.expire(now) { haptics += 1 }
        precondition(timer.deadline == nil && haptics == 1)
        timer.start()
        timer.setActive(false)
        now = timer.deadline!
        timer.expire(now) { haptics += 1 }
        precondition(alerts.pending == now && haptics == 1 && timer.deadline == nil)
        timer.start()
        let missed = timer.deadline!
        now = missed.addingTimeInterval(2)
        timer.setActive(true)
        timer.expire(missed) { haptics += 1 }
        precondition(haptics == 1 && timer.deadline == nil)
        timer.start()
        timer.stop()
        precondition(alerts.pending == nil && timer.deadline == nil)
        timer.start()
        timer.finish()
        precondition(alerts.pending == nil && defaults.object(forKey: "restEnd") == nil)
        timer.start()
        now.addTimeInterval(91)
        timer = launch()
        precondition(alerts.pending == nil && timer.deadline == nil)
        timer.start()
        defaults.set(false, forKey: "editorOpen")
        timer = launch()
        precondition(alerts.pending == nil && timer.deadline == nil)

        // The first save already contains the completed final set.
        defaults.removeObject(forKey: "activeWorkoutID")
        defaults.set(false, forKey: "editorOpen")
        var untracked = WorkoutSessions(defaults: defaults) { timer.finish() }
        let completed = Workout(id: 2, date: Day.key(), title: "Single set",
                                sets: [LiftSet(exercise: "Bench", completed: true)])
        timer.start()
        precondition(!untracked.track(completed) && untracked.activeID == 0)
        precondition(alerts.pending == now.addingTimeInterval(90))
        untracked.closeEditor(completed.id)
        precondition(alerts.pending == nil && timer.deadline == nil)
        precondition(defaults.object(forKey: "restEnd") == nil)

        defaults.set(true, forKey: "editorOpen")
        timer.start()
        defaults.set(0, forKey: "restSeconds")
        timer.start()
        precondition(alerts.pending == nil && timer.deadline == nil)
        print("Rest timer checks passed")
    }
}
