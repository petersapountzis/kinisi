// swiftc ios/Kinisi/{Models,WeeklyPlan,WorkoutPlanner}.swift ios/Tests/WorkoutPlannerTests.swift -o /tmp/planner-tests && /tmp/planner-tests
import Foundation

@main struct WorkoutPlannerTests {
    @MainActor static func main() async throws {
        let today = Day.formatter.date(from: "2027-01-04")!
        let set = LiftSet(exercise: "Leg Curl", exerciseId: "364", reps: 8, weight: 50, completed: true, rir: 2)
        let session = Workout(id: 321, date: "2026-12-08", title: "Private title", garminActivityId: 88,
                              sets: [set, LiftSet(exercise: "Skipped")], notes: "Private notes")
        var old = session
        old.date = "2026-12-07"
        var activity = Activity(activityId: 77, activityName: "Private route", startTimeLocal: "2027-01-04 12:00:00",
                                notes: "Private", activityType: ActivityType(typeKey: "running"),
                                distance: 5000, duration: 1500, averageHR: 148)
        precondition(activity.syncLabel == "Synced from Garmin")
        var imported = activity
        imported.activityId = 1 << 51
        precondition(imported.syncLabel == "Synced from Fitbit")
        imported.activityId = 2 << 51
        precondition(imported.syncLabel == "Synced from WHOOP")
        let run = activity
        activity.alternateIDs = [88]
        let planned = Plan(id: 456, date: "2027-01-10", title: "Long run", kind: "run", notes: "Private")
        var input = PlannerInput(prompt: "45 minute upper body workout", now: today, goals: .init(miles: 12, runs: 2, lifts: 3),
                                 workouts: [session, old], activities: [run, activity],
                                 plans: [planned, Plan(date: "2027-01-11", title: "Later"), Plan(date: "2027-01-05", title: "Skip", status: "skipped")])
        precondition(input.history.count == 2 && input.history.first?.meters == 5000)
        precondition(input.history.last?.sets.count == 1 && input.upcoming.count == 1)
        precondition(input.history.last?.sets.first?.hold == nil)
        var rehab = session
        rehab.title = "Private Lower Rehab"
        var partial = session
        partial.sets.append(LiftSet(exercise: "Leg Curl"))
        for workout in [rehab, partial] {
            let held = PlannerInput(prompt: "Lift", now: today, goals: input.weeklyGoals,
                                    workouts: [workout], activities: [], plans: [])
            let encoded = String(decoding: try held.encoded(), as: UTF8.self)
            precondition(held.history.first?.sets.first?.hold == true && !encoded.contains("Private"))
        }
        input.conversation = [.init("Plan a run", reply: "Try this", plans: [planned])]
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
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func launch(_ profile: String = "Alex") throws -> CoachHistory {
            try CoachHistory(profile: profile, directory: directory)
        }
        var history = try launch()
        let first = "  Plan\n" + String(repeating: "legs ", count: 12)
        try history.append(first, reply: response, now: today)
        let original = history.activeID!
        let draftID = history.messages[0].drafts[0].id
        let clarification = PlannerReply(action: "clarify", message: "How long?", plans: [])
        for index in 1...4 {
            history.open(nil)
            try history.append("Other \(index)", reply: clarification)
        }
        let five = history.chats.map(\.id)
        history.open(nil)
        precondition(history.context.isEmpty && history.chats.count == 5)
        history = try launch(" Alex ")
        precondition(history.chats.map(\.id) == five && history.activeID == five.first)
        history.open(original)
        precondition(history.chats.last?.updated == today && history.chats.last?.title.count == 48)
        precondition(history.messages[0].prompt == first && history.messages[0].reply == "Draft")
        let restored = history.messages[0].drafts[0]
        precondition(restored.id == draftID && restored.plan == response.plans[0] && !restored.saved)
        precondition(history.context[0].drafts.first?.sets.first?.exerciseId == "364")
        try history.markSaved(draftID)
        history = try launch()
        precondition(history.activeID == original && history.messages[0].drafts[0].saved)
        for index in 1...4 { try history.append("Follow \(index)", reply: clarification) }
        history = try launch()
        precondition(history.messages.count == 5 && history.messages[0].drafts[0].saved)
        precondition(history.context.map(\.prompt) == ["Follow 2", "Follow 3", "Follow 4"])
        let archive = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let json = try String(contentsOf: archive[0], encoding: .utf8)
        for field in ["weeklyGoals", "history", "upcoming", "Private", "apiKey", "credentials"] {
            precondition(!json.contains(field))
        }
        var other = try launch("Sam")
        precondition(other.chats.isEmpty)
        try other.append("Separate", reply: clarification)
        history.open(nil)
        try history.append("Sixth", reply: clarification)
        history = try launch()
        precondition(history.chats.count == 5 && history.chats.first?.title == "Sixth")
        precondition(!history.chats.contains { $0.id == five[3] })
        try history.delete(original)
        precondition(history.messages.first?.prompt == "Sixth")
        try history.delete(history.activeID!)
        precondition(history.messages.isEmpty && history.context.isEmpty)
        history = try launch()
        precondition(history.chats.map(\.id) == Array(five.prefix(3)))
        other = try launch("Sam")
        precondition(other.chats.count == 1 && other.messages.first?.prompt == "Separate")
        // Hold the old view’s reply until Alex returns and deletes a different chat.
        var stale = history
        // MainActor queues this completion until the next await below.
        let delayed = Task { @MainActor in
            try stale.append("Late reply", reply: clarification)
        }
        delayed.cancel()
        other = try launch("Sam")
        history = try launch()
        try history.delete(five[1])
        do {
            try await delayed.value
            preconditionFailure("Closed Coach session wrote a late reply")
        } catch is CancellationError {}
        history = try launch()
        precondition(history.chats.map(\.id) == [five[0], five[2]])
        precondition(history.messages.count == 1)
        // A failed disk write must leave the conversation available for retry.
        for index in 1...3 {
            history.open(nil)
            try history.append("Extra \(index)", reply: clarification)
        }
        let before = history.chats.map(\.id)
        precondition(before.count == 5)
        history.open(nil)
        try FileManager.default.removeItem(at: directory)
        do {
            try history.append("Failed sixth", reply: clarification)
            preconditionFailure("Append requires a writable archive")
        } catch {
            precondition(history.activeID == nil && history.chats.map(\.id) == before)
        }
        let active = other.activeID!
        do {
            try other.delete(active)
            preconditionFailure("Deletion requires a writable archive")
        } catch {
            precondition(other.activeID == active && other.chats.count == 1, "Lost chat after failed delete")
        }
        print("Planner context, draft and history checks passed")
    }
}
