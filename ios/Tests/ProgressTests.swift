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
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let booking = Plan(date: today, title: "5 mi", kind: "run")
        var overlap = ImportReview([first, copy], plans: [booking], defaults: defaults)
        let duplicate = overlap.pending[0]
        precondition(overlap.schedule.plans == [booking])
        overlap.choose(String(copy.id), for: duplicate, defaults: defaults)
        let reloaded = ImportReview([copy, first], plans: [booking], defaults: defaults)
        for state in [overlap, reloaded] {
            precondition(state.schedule.plans.isEmpty && state.counted.map(\.id) == [copy.id])
            precondition(state.counted[0].runComparison == "5 mi planned · −4.00 mi")
        }
        let distinct = ImportReview(imports, plans: [booking], defaults: defaults)
        precondition(distinct.schedule.plans == [booking] && distinct.counted.count == 2)
        overlap.choose(nil, for: duplicate, defaults: defaults)
        precondition(overlap.schedule.plans == [booking] && overlap.counted == [first, copy])

        var review = ImportReview(imports, defaults: defaults)
        precondition(review.pending.count == 1 && review.counted == imports)
        let pair = review.pending[0]
        review.choose(String(first.id), for: pair, defaults: defaults)
        let restarted = ImportReview(imports.reversed(), defaults: UserDefaults(suiteName: suite)!)
        let counted = restarted.counted
        precondition(restarted.pending.isEmpty && counted.map(\.id) == [later.id, first.id])
        func week(_ items: [Activity], _ lifts: [Workout] = []) -> WeeklyPlan {
            WeeklyPlan(today: Day.formatter.date(from: today)!, activities: items, workouts: lifts,
                       plans: [], forecast: [], mileGoal: 3, runGoal: 3, liftGoal: 2)
        }
        precondition(week(imports).routes.isEmpty)
        precondition(week(counted).runs == 2 && week(counted).miles == 2 && week(counted).routes.count == 1)
        review.choose(nil, for: pair, defaults: defaults)
        precondition(review.pending.count == 1 && review.counted == imports)
        review.choose("both", for: pair, defaults: defaults)
        review = ImportReview(imports, defaults: defaults)
        precondition(review.pending.isEmpty && review.counted == imports)
        review.choose(nil, for: pair, defaults: defaults)
        var mismatch = copy
        mismatch.distance = 3000
        precondition(ImportReview([first, mismatch], defaults: defaults).pairs.isEmpty)
        mismatch.distance = nil
        precondition(ImportReview([first, mismatch], defaults: defaults).pairs.count == 1)
        mismatch.duration = 400
        precondition(ImportReview([first, mismatch], defaults: defaults).pairs.isEmpty)
        mismatch.duration = nil
        precondition(ImportReview([first, mismatch], defaults: defaults).pairs.isEmpty)
        mismatch = copy
        mismatch.activityId = 12
        precondition(ImportReview([first, mismatch], defaults: defaults).pairs.isEmpty)
        copy.activityType.typeKey = "strength_training"
        precondition(ImportReview([first, copy], defaults: defaults).pairs.isEmpty)
        first.activityType = copy.activityType
        first.notes = "Original notes"
        copy.notes = "Other notes"
        var lift = workouts[0]
        lift.garminActivityId = first.id
        review = ImportReview([first, copy], defaults: defaults)
        review.choose(String(copy.id), for: review.pending[0], defaults: defaults)
        precondition(review.all == [first, copy] && review.counted[0].represents(lift.garminActivityId))
        precondition(week(review.counted, [lift]).lifts == 1)
        precondition(TrainingProgress(window: window, workouts: [lift], activities: review.counted).current.sets == 3)
        precondition(TrainingProgress(window: window, workouts: [], activities: counted).current.miles == 2,
                     "Choosing one morning run must leave two miles including the afternoon run")
        var third = copy
        third.activityId = (2 << 51) + 11
        review = ImportReview([first, copy, third], defaults: defaults)
        precondition(review.pending.count == 1 && !review.canChoose(third, over: copy))
        review.choose(String(copy.id), for: review.pending[0], defaults: defaults)
        precondition(review.counted.count == 1 && review.pending.isEmpty)
        precondition(week(review.counted, [lift]).lifts == 1)
        print("Progress checks passed")
    }
}
