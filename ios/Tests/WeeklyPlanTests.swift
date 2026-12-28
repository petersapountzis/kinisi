// swiftc ios/Kinisi/{Models,WeeklyPlan}.swift ios/Tests/WeeklyPlanTests.swift -o /tmp/weekly-tests && /tmp/weekly-tests
import Foundation

@main
struct WeeklyPlanTests {
    static func testSessionMoves() {
        let friday = "2026-12-25", sunday = "2026-12-27"
        var run = Plan(id: 7, date: friday, title: "4 mi run", kind: "run", notes: "Easy")
        var lift = Workout(id: 7, date: friday, title: "Upper", sets: [LiftSet(exercise: "Bench", reps: 8)])
        let drag = ScheduledSession(run)!
        let liftDrag = ScheduledSession(lift)!
        func move(_ item: ScheduledSession, to day: String = "2026-12-27") -> (path: String, body: any Encodable)? {
            item.moved(to: day, plans: [run], workouts: [lift])
        }
        precondition(move(drag, to: friday) == nil)
        run.notes = "Updated during drag"
        let moved = move(drag)!
        run.date = sunday
        precondition(moved.path == "plans/7" && moved.body as? Plan == run)
        precondition(move(drag, to: "2026-12-28") == nil)
        run.date = friday
        for status in ["completed", "skipped"] {
            run.status = status
            precondition(ScheduledSession(run) == nil && move(drag) == nil)
        }
        precondition(ScheduledSession(lift, activeID: lift.id) == nil)
        precondition(liftDrag.moved(to: sunday, plans: [], workouts: [lift], activeID: lift.id) == nil)
        let movedLift = move(liftDrag)!
        lift.date = sunday
        precondition(movedLift.path == "workouts/7" && movedLift.body as? Workout == lift)
        lift.date = friday
        lift.garminActivityId = 3
        precondition(move(liftDrag) == nil)
        lift.garminActivityId = nil
        lift.sets[0].completed = true
        precondition(move(liftDrag) == nil)
    }

    static func main() {
        testSessionMoves()
        func activity(_ date: String, _ miles: Double, _ kind: String = "running") -> Activity {
            Activity(activityId: 12, activityName: "", startTimeLocal: date, notes: "",
                     activityType: ActivityType(typeKey: kind), distance: miles * 1609.344)
        }
        let thursday = "2026-12-24"
        let matched = Plan(matchedActivityId: 12, runComparison: "5 mi planned · −0.20 mi",
                           date: thursday, title: "5 mi", kind: "run", status: "completed")
        let pending = Plan(date: thursday, title: "Another run", kind: "run")
        let schedule = TrainingSchedule(activities: [activity(thursday, 4.8)], plans: [matched, pending])
        precondition(schedule.plans == [pending] && schedule.activities.count == 1)
        precondition(schedule.activities[0].runComparison == matched.runComparison)
        precondition(schedule.activities[0].detail.contains("5 mi planned · −0.20 mi"))
        precondition(abs(schedule.activities[0].miles - 4.8) < 0.001)
        let history = [activity("2026-12-18", 7), activity("2026-12-21", 4)]
        func plan(_ activities: [Activity], _ bookings: [Plan] = [], day: String = thursday) -> WeeklyPlan {
            WeeklyPlan(today: Day.formatter.date(from: day)!, activities: activities,
                       workouts: [Workout(date: thursday, title: "Upper", garminActivityId: 12,
                                          sets: [LiftSet(exercise: "Bench", completed: true)])],
                       plans: bookings, forecast: [Suggestion(date: "2026-12-25", title: "Lower", reason: "", exercises: [])],
                       mileGoal: 14, runGoal: 3, liftGoal: 1)
        }
        let week = plan(history + [activity(thursday, 0, "strength_training")])
        precondition(week.lifts == 1 && week.suggestions.isEmpty)
        precondition(week.runs == 1 && week.routes.count == 2)
        let friday = week.routes["2026-12-25"]!
        precondition(friday.plannedMiles == 5)
        let reserved = plan(history, [friday])
        precondition(reserved.routes.count == 1 && reserved.routes.values.first?.plannedMiles == 5)
        let synced = plan(history + [activity("2026-12-25", 6)], [friday], day: "2026-12-25")
        precondition(synced.routes.count == 1 && synced.routes.values.first?.plannedMiles == 4)
        precondition(plan(history + [activity(thursday, 10)]).routes.isEmpty)
        let sunday = plan(history, day: "2026-12-27")
        precondition(sunday.routes.count == 1 && sunday.routes.values.first?.plannedMiles == 5)
        let monday = "2026-12-21"
        let tuesday = "2026-12-22"
        let fridayKey = "2026-12-25"
        let saturday = "2026-12-26"
        func hybrid(_ runs: [Activity], on today: String = monday, plans: [Plan] = [],
                    lifts: [Workout] = [], forecast: [Suggestion] = [], miles: Double = 8) -> WeeklyPlan {
            WeeklyPlan(today: Day.formatter.date(from: today)!, activities: runs, workouts: lifts,
                       plans: plans, forecast: forecast, mileGoal: miles, runGoal: 1, liftGoal: 0)
        }
        func timed(_ day: String, _ miles: Double, _ seconds: Double, _ avg: Double, _ peak: Double) -> Activity {
            var run = activity(day, miles)
            run.duration = seconds
            run.averageHR = avg
            run.maxHR = peak
            return run
        }
        let usual = ["2026-11-23", "2026-11-30", "2026-12-07", "2026-12-14"].map {
            timed($0, 4, 2000, 150, 170)
        }
        let summary = hybrid(usual + [activity(monday, 6)])
        precondition(summary.loadSummary == "+50% vs usual")
        precondition(summary.runEstimate(for: activity(monday, 6))?.kind == .long)
        precondition(summary.runEstimate(for: timed(monday, 3, 1800, 140, 165))?.kind == .easy)
        var run = timed(monday, 8.01, 3637, 154, 180)
        let subtitle = run.detail
        precondition(subtitle == "8.01 mi · 7:34 /mi · 61 min · 154 bpm", subtitle)
        precondition(activity(monday, 4).detail == "4.00 mi")
        run.distance = nil
        precondition(run.detail == "61 min · 154 bpm")
        run.duration = nil
        precondition(run.detail == "154 bpm")
        run.averageHR = nil
        precondition(run.detail.isEmpty)
        let possible = summary.runEstimate(for: timed(monday, 3, 1350, 152, 190))
        precondition(possible?.kind == .intervals && possible?.label == "Possible intervals")
        precondition(summary.runEstimate(for: activity(monday, 4))?.kind == .unknown)
        precondition(summary.runEstimate(for: activity(monday, 0, "strength_training")) == nil)
        precondition(WeeklyPlan.runEstimate(for: activity("2026-11-01", 10), history: usual)?.kind == .unknown)
        precondition(hybrid([activity(monday, 6)]).loadSummary == "Learning baseline")
        precondition(hybrid([]).loadSummary == "No sessions")
        var track = activity(monday, 4)
        track.activityName = "6 × 400m"
        precondition(WeeklyPlan.runEstimate(for: track, history: [])?.kind == .intervals)

        let distances = usual + [activity("2026-11-21", 8)]
        let legPlan = Plan(date: tuesday, title: "Full body")
        let long = hybrid(distances, plans: [legPlan])
        let route = long.routes.values.first!
        precondition(route.date >= thursday && route.plannedMiles == 8)
        precondition(route.notes.contains("lower-body"))
        let bench = LiftSet(exercise: "Bench press", reps: 8)
        let session = Plan(id: 42, date: tuesday, title: "Session A",
                           sets: [bench, LiftSet(exercise: "Back squat", reps: 5)])
        precondition(hybrid(distances, plans: [session]).routes == long.routes)
        var upperOnly = session
        upperOnly.sets = [bench]
        precondition(hybrid(distances, plans: [upperOnly]).routes[monday]?.plannedMiles == 8)
        var skippedSession = session
        skippedSession.status = "skipped"
        precondition(hybrid(distances, plans: [skippedSession]).routes[monday]?.plannedMiles == 8)

        let move = ScheduledSession(session)!.moved(to: fridayKey, plans: [session], workouts: [])!
        let rescheduled = move.body as! Plan
        var expected = session
        expected.date = fridayKey
        precondition(hybrid(distances, plans: [rescheduled]).routes[monday]?.plannedMiles == 8)
        precondition(rescheduled == expected && session.date == tuesday)
        precondition(hybrid(distances, on: "2026-12-27", plans: [
            Plan(date: "2026-12-28", title: "Session A", sets: session.sets)
        ]).routes["2026-12-27"]?.plannedMiles == 4)

        let bookedLong = Plan(date: tuesday, title: "8 mi run", kind: "run")
        let lower = Suggestion(date: monday, title: "Lower body", reason: "", exercises: [])
        let moved = hybrid(distances, plans: [bookedLong], forecast: [lower])
        precondition(moved.suggestions.first?.date == thursday)
        precondition(moved.routes.isEmpty && bookedLong.date == tuesday)
        let upper = Suggestion(date: monday, title: "Upper body", reason: "", exercises: [])
        precondition(hybrid(distances, plans: [bookedLong], forecast: [upper]).suggestions.first?.date == monday)
        let priorLong = hybrid(distances + [activity("2026-12-20", 8)], forecast: [lower])
        precondition(priorLong.suggestions.first?.date == tuesday)
        let sundayOnly = hybrid(distances, on: "2026-12-27", plans: [Plan(date: "2026-12-28", title: "Legs")])
        precondition(sundayOnly.routes.values.first?.plannedMiles == 4)
        let abandoned = Plan(date: monday, title: "4 mi run", kind: "run")
        let skip = Plan(date: fridayKey, title: "Run", kind: "run", status: "skipped")
        let adjusted = hybrid(distances, on: fridayKey, plans: [abandoned, skip])
        precondition(adjusted.routes[fridayKey] == nil)
        precondition(adjusted.routes.values.first?.plannedMiles == 4)
        precondition(adjusted.routes.values.first?.notes.contains("missed") == true)
        let later = Suggestion(date: saturday, title: "Lower body", reason: "", exercises: [])
        let missed = hybrid(distances, on: thursday, plans: [legPlan], forecast: [later])
        precondition(missed.suggestions.first?.date == thursday)
        precondition(missed.suggestions.first?.reason.contains("missed") == true)
        let skippedLift = Plan(date: thursday, title: "Upper body", status: "skipped")
        let skipped = hybrid(distances, on: thursday, plans: [skippedLift])
        precondition(skipped.routes[thursday] == nil)
        let linkedWorkout = Workout(date: monday, title: "Upper", garminActivityId: 12,
                                    sets: [LiftSet(exercise: "Bench", completed: true), LiftSet(exercise: "Row")])
        let linkedWeek = hybrid([activity(monday, 0, "strength_training")], lifts: [linkedWorkout])
        precondition(linkedWeek.lifts == 1 && linkedWeek.loadDetail.contains("1 set"))
        let sets = ["2026-12-07", "2026-12-14", monday].map { day in
            Workout(date: day, title: "Upper", sets: [LiftSet(exercise: "Bench", completed: true)])
        }
        let mixed = hybrid(usual + [activity(monday, 6)], lifts: sets)
        precondition(mixed.loadSummary == "+25% vs usual")
        let high = hybrid(distances + [activity("2026-12-19", 7.5)], lifts: [])
        precondition(high.routes.values.first?.plannedMiles == 4)
        precondition(high.routes.values.first?.notes.contains("seven-day volume") == true)
        print("Weekly plan checks passed")
    }
}
