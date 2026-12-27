// swiftc ios/Kinisi/{Models,WeeklyPlan,WorkoutPlanner}.swift ios/Tests/WorkoutPlannerTests.swift -o /tmp/planner-tests && /tmp/planner-tests
import Foundation

@main struct WorkoutPlannerTests {
    static func main() throws {
        let today = Day.formatter.date(from: "2027-01-04")!
        let set = LiftSet(exercise: "Leg Curl", exerciseId: "364", reps: 8, weight: 50, completed: true, rir: 2)
        let session = Workout(id: 321, date: "2026-12-08", title: "Private title", garminActivityId: 88,
                              sets: [set, LiftSet(exercise: "Skipped")], notes: "Private notes")
        var old = session
        old.date = "2026-12-07"
        var activity = Activity(activityId: 77, activityName: "Private route", startTimeLocal: "2027-01-04 12:00:00",
                                notes: "Private", activityType: ActivityType(typeKey: "running"),
                                distance: 5000, duration: 1500, averageHR: 148)
        let run = activity
        activity.alternateIDs = [88]
        let planned = Plan(id: 456, date: "2027-01-10", title: "Long run", kind: "run", notes: "Private")
        var input = PlannerInput(prompt: "45 minute upper body workout", now: today, goals: .init(miles: 12, runs: 2, lifts: 3),
                                 workouts: [session, old], activities: [run, activity],
                                 plans: [planned, Plan(date: "2027-01-11", title: "Later"), Plan(date: "2027-01-05", title: "Skip", status: "skipped")])
        precondition(input.history.count == 2 && input.history.first?.meters == 5000)
        precondition(input.history.last?.sets.count == 1 && input.upcoming.count == 1)
        input.conversation = [.init("Plan a run", PlannerReply(action: "propose", message: "Try this", plans: [planned]))]
        let data = try input.encoded()
        let payload = String(decoding: data, as: UTF8.self)
        for field in ["Private", "Skipped", "average_hr", "activity_id", "321", "456", "2026-12-07", "2027-01-11"] {
            precondition(!payload.contains(field), field)
        }
        for field in ["conversation", "Try this", "Plan a run", "drafts", "weekly_goals", "exercise_id", "Long run", "2026-12-08", "2027-01-10"] {
            precondition(payload.contains(field), field)
        }
        let draft = #"{"action":"propose","message":"Draft","plans":[{"id":0,"title":"Legs","date":"2027-01-04","status":"planned","kind":"strength","notes":"","sets":[{"exercise":"Leg Curl","exercise_id":"364","completed":false,"unit":"lb","reps":8,"weight":50}]}]}"#
        let response = try PlannerReply.decode(Data(draft.utf8))
        precondition(response.plans.first?.sets.first?.exerciseId == "364")
        for bad in [draft.replacingOccurrences(of: "propose", with: "safety_stop"),
                    draft.replacingOccurrences(of: #""id":0"#, with: #""id":123"#),
                    draft.replacingOccurrences(of: "false", with: "true")] {
            precondition((try? PlannerReply.decode(Data(bad.utf8))) == nil)
        }
        print("Planner context and draft checks passed")
    }
}
