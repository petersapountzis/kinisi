// swiftc ios/Kinisi/{Models,WeeklyPlan,TrainingProgressView}.swift ios/Tests/ProgressTests.swift -o /tmp/kinisi-progress-tests && /tmp/kinisi-progress-tests
import Foundation

@main
struct ProgressTests {
    static func main() {
        let today = "2026-12-24"
        let window = ProgressWindow(days: 7, offset: 0, today: Day.formatter.date(from: today)!)
        precondition(window.start == "2026-12-18" && window.prior == "2026-12-11")
        let bench = LiftSet(exercise: "DB bench", reps: 6, weight: 65, completed: true, rir: 0)
        let bss = LiftSet(exercise: "BSS", reps: 8, weight: 120, completed: true)
        let kg = LiftSet(exercise: "Squat", reps: 1, weight: 100, unit: "kg", completed: true)
        let draft = LiftSet(exercise: "DB bench", reps: 10, weight: 100)
        var older = bench
        older.weight = 60
        let workouts = [
            Workout(date: today, title: "Full", sets: [bench, bss, draft, kg]),
            Workout(date: "2026-12-17", title: "Earlier", sets: [older]),
            Workout(date: "2026-12-25", title: "Future", sets: [bench]),
            Workout(date: window.start, title: "Unfinished", sets: [draft])
        ]
        func run(_ id: Int64, _ seconds: Double, _ hr: Double?) -> Activity {
            Activity(activityId: id, activityName: "Run", startTimeLocal: today, notes: "",
                     activityType: ActivityType(typeKey: "running"), distance: 1609.344, duration: seconds, averageHR: hr)
        }
        let data = TrainingProgress(window: window, workouts: workouts, activities: [
            run(1, 400, 150), run(2, 600, 130), run(3, 500, nil)])
        precondition(data.current.sets == 3 && data.previous.sets == 1)
        precondition(abs(data.current.pounds - (780 + 960 + 220.462)) < 0.01)
        precondition(data.records.count == 1 && data.records.first?.estimate == 78)
        precondition(data.current.lifted == [today] && data.current.ran == [today])
        precondition(data.runs[today]?.pace == 500 && data.runs[today]?.bpm == 138)
        let rehab = TrainingProgress(window: window, workouts: [Workout(date: today, title: "Lower rehab", sets: [kg])], activities: [])
        precondition(rehab.peaks.isEmpty && rehab.current.sets == 1)
        let empty = TrainingProgress(window: window, workouts: [], activities: [])
        precondition(empty.peaks.isEmpty && empty.records.isEmpty && empty.current.active.isEmpty)
        var first = run(10, 500, nil)
        first.startTimeLocal += " 08:00:00"
        var copy = first
        copy.activityId = (1 << 51) + 10
        copy.startTimeLocal = today + " 08:00:45"
        var later = copy
        later.activityId += 1
        later.startTimeLocal = today + " 15:00:00"
        let imports = [first, copy, later]
        let counted = imports
        precondition(TrainingProgress(window: window, workouts: [], activities: counted).current.miles == 2,
                     "Choosing one morning run must leave two miles including the afternoon run")
        print("Progress checks passed")
    }
}
