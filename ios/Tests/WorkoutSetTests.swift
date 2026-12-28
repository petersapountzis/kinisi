// swiftc ios/Kinisi/{Models,WorkoutEditor}.swift ios/Tests/WorkoutSetTests.swift -o /tmp/kinisi-set-tests && /tmp/kinisi-set-tests
import Foundation

@main
struct WorkoutSetTests {
    static func checkCopies() throws {
        let reps = LiftSet(exercise: "Press", exerciseId: "press", reps: 8, weight: 22.5,
                           unit: "kg", completed: true, rir: 2)
        let hold = LiftSet(exercise: "Press", exerciseId: "press", weight: 10,
                           completed: true, durationSeconds: 30)
        let blank = LiftSet(exercise: "Custom")
        let lift = Workout(id: 12, date: "2025-01-01", title: "Upper", garminActivityId: 42,
                           sets: [reps, hold, blank, reps], notes: "Slow", sourcePlanId: 9)
        let source = Plan(id: 9, date: lift.date, title: lift.title, status: "completed",
                          notes: "Slow", sets: lift.sets)
        var press = reps
        press.completed = false
        press.rir = nil
        var timed = hold
        timed.completed = false
        let expected = Plan(date: Day.key(), title: "Upper", notes: "Slow", sets: [press, timed, blank, press])
        precondition(lift.repeatPlan() == expected && source.strengthCopy() == expected)

        // Cancel an edited review by dropping it, then reopen from the saved source.
        var review = source.strengthCopy()
        review.date = "2027-02-10"
        review.sets.removeFirst()
        review = source.strengthCopy()
        precondition(review == expected && source.sets == lift.sets && source.date == lift.date)
        var moves = DraftMove.make(review.sets, suggestion: nil)
        precondition(moves.flatMap(\.sets) == expected.sets)
        moves[1].rows[0].reps = "45"
        review.date = "2027-02-11"
        review.sets = moves.flatMap(\.sets)
        let saved = try JSONDecoder().decode(Plan.self, from: JSONEncoder().encode(review))
        let started = saved.workoutToStart(on: saved.date)
        timed.durationSeconds = 45
        precondition(started == Workout(date: "2027-02-11", title: "Upper",
                                        sets: [press, timed, blank, press], notes: "Slow"))
        precondition(source.workoutToStart(on: Day.key()).sourcePlanId == source.id)
    }

    @MainActor static func checkReorder() throws {
        let logged = LiftSet(exercise: "Press", reps: 8, weight: 42.5, unit: "kg", completed: true, rir: 1)
        let pending = LiftSet(exercise: "Press", reps: 6, weight: 45, unit: "kg")
        let hold = LiftSet(exercise: "Hold", completed: true, durationSeconds: 30)
        let row = LiftSet(exercise: "Row", reps: 10)
        let original = [logged, pending, hold, row]
        let workout = Workout(id: 42, date: Day.key(), title: "Upper", sets: original, notes: "Slow")
        let routine = Routine(workout)
        let future = routine.plan(on: "2030-01-01")
        let cards = DraftMove.make(original, suggestion: nil)
        var draft = SessionDraft(workout: workout, moves: cards)
        draft.reorder(from: IndexSet(integer: 2), to: 0)
        precondition(draft.moves == [cards[2], cards[0], cards[1]])
        draft.reorder(from: IndexSet(integer: 1), to: 3)
        precondition(draft.moves == [cards[2], cards[1], cards[0]])
        draft.reorder(from: IndexSet(integer: 1), to: 0)
        precondition(draft.moves == [cards[1], cards[2], cards[0]])
        precondition(draft.done == 2 && draft.total == 4 && draft.issue == nil)

        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var sessions = WorkoutSessions(defaults: defaults) {}
        precondition(sessions.track(draft.payload))
        sessions.closeEditor(workout.id)
        let data = try JSONEncoder().encode(draft.payload)
        let reopened = try JSONDecoder().decode(Workout.self, from: data)
        sessions = WorkoutSessions(defaults: defaults) {}
        precondition(sessions.active(in: [reopened]) == reopened)
        precondition(reopened.sets == [hold, row, logged, pending] && reopened.notes == workout.notes)
        precondition(DraftMove.make(reopened.sets, suggestion: nil).map(\.sets) == [[hold], [row], [logged, pending]])
        sessions.finish(reopened)
        precondition(sessions.isFinished(reopened) && sessions.activeID == 0)
        precondition(routine.sets == Routine(workout).sets && future.sets == routine.sets)

        var second = workout
        second.id = 43
        second.sets = [logged, row, pending]
        var repeated = SessionDraft(workout: second, moves: DraftMove.make(second.sets, suggestion: nil))
        repeated.reorder(from: IndexSet(integer: 2), to: 0)
        let groups = [[pending], [logged], [row]]
        precondition(DraftMove.make(repeated.payload.sets, suggestion: nil).map(\.sets) == groups)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        precondition(sessions.track(repeated.payload))
        sessions.closeEditor(second.id)
        let saved = try decoder.decode(Workout.self, from: encoder.encode(repeated.payload))
        sessions = WorkoutSessions(defaults: defaults) {}
        precondition(sessions.active(in: [saved]) == saved)
        var resumed = SessionDraft(workout: saved, moves: DraftMove.make(saved.sets, suggestion: nil))
        precondition(resumed.moves.map(\.sets) == groups)
        let finished = try decoder.decode(Workout.self, from: encoder.encode(resumed.payload))
        sessions.finish(finished)
        precondition(sessions.isFinished(finished))
        precondition(DraftMove.make(finished.sets, suggestion: nil).map(\.sets) == groups)
        resumed.moves.removeFirst()
        precondition(resumed.payload.sets == [logged, row])
    }

    static func checkSetEditor() throws {
        let pending = DraftSet(reps: "10", weight: "100")
        var edit = pending.logDraft
        precondition(edit.id == pending.id && edit.reps.isEmpty && edit.weight == "100" && edit.rir == nil)
        edit.reps = "8"
        edit.weight = "110"
        for rating in [nil, 0, 1, 2, 3, 4, 5, nil] as [Int?] {
            edit.rir = rating
            precondition(edit.canFinish && edit.completed)
            let sets = DraftMove(name: "Bench", rows: [edit]).sets
            let saved = try JSONDecoder().decode([LiftSet].self, from: JSONEncoder().encode(sets))
            let row = DraftMove.make(saved, suggestion: nil)[0].rows[0]
            edit = row.logDraft
            precondition(edit == row && edit.count == 8 && edit.load == 110 && edit.rir == rating)
            precondition(edit.effortLabel == (rating == 5 ? "5+" : rating.map(String.init) ?? "Optional"))
            // Cancel drops the local changes without modifying the saved row.
            var cancelled = row.logDraft
            cancelled.rir = rating == nil ? 0 : nil
            cancelled.reps = "9"
            precondition(row.logDraft == edit && cancelled != edit)
        }
        let hold = DraftSet(reps: "30", timed: true, completed: true, rir: 2)
        precondition(DraftMove(name: "Hold", rows: [hold]).sets[0].rir == nil)
    }

    @MainActor static func main() throws {
        try checkReorder()
        try checkSetEditor()
        try checkCopies()
        for rating in [-1, 6] {
            let invalid = DraftSet(reps: "8", weight: "20", completed: true, rir: rating)
            precondition(!invalid.canFinish, "Invalid RIR must block saving")
        }
        let first = LiftSet(exercise: "Bench", reps: 10, weight: 100, completed: true, rir: 3)
        let last = LiftSet(exercise: "Bench", reps: 8, weight: 110, completed: true, rir: 1)
        let blank = LiftSet(exercise: "Bench")
        let hold = LiftSet(exercise: "Hold", unit: "kg", completed: true, durationSeconds: 45)
        let source = Workout(id: 19, date: "2026-12-01", title: "Upper A", garminActivityId: 7,
                             sets: [first, last, hold], notes: "Slow", sourcePlanId: 3)
        var routine = Routine(source)
        routine.id = 8
        let targets = [LiftSet(exercise: "Bench", reps: 10, weight: 100),
                       LiftSet(exercise: "Bench", reps: 8, weight: 110),
                       LiftSet(exercise: "Hold", unit: "kg", durationSeconds: 45)]
        let today = routine.workoutToday()
        var week = routine.plan(on: "2026-12-08")
        let nextWeek = routine.plan(on: "2026-12-15")
        let copy = routine.duplicate()
        precondition(copy.id == 0 && copy.title == "Upper A copy" && copy.sets == targets)
        precondition(week.id == 0 && week.status == "planned" && week.kind == "strength")
        precondition(week.date == "2026-12-08" && week.notes == "Slow")
        let roundTrip = try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(routine))
        precondition(roundTrip.sets == targets && roundTrip.id == 8)
        routine.sets.removeAll()
        week.sets[0].weight = 50
        precondition(nextWeek.sets == targets && nextWeek.date == "2026-12-15")
        precondition(today == Workout(date: Day.key(), title: "Upper A", sets: targets, notes: "Slow"))
        precondition(source.sets[0].completed && source.sets[0].rir == 3)
        var move = DraftMove.make([first, last, blank], suggestion: nil)[0]
        move.applyTargets(move.lastEntered)
        precondition(move.sets == [first, last, LiftSet(exercise: "Bench", reps: 8, weight: 110)])
        move.applyTargets(move.rows.first)
        precondition(move.sets == [first, last, LiftSet(exercise: "Bench", reps: 10, weight: 100)])
        move.timed = true
        precondition(!move.timed)
        precondition(move.rows[0].copyTargets().rir == nil)

        var plank = DraftMove(name: "Plank", rows: [DraftSet(reps: "10"), DraftSet()])
        plank.timed = true
        precondition(plank.rows[0].reps.isEmpty && plank.sets[0].durationSeconds == 0)
        plank.rows[0].reps = "45"
        precondition(plank.rows[0].canFinish)
        plank.rows[0].completed = true
        plank.applyTargets(plank.lastEntered)
        precondition(plank.sets.allSatisfy { $0.durationSeconds == 45 && $0.reps == nil })
        precondition(plank.rows[0].copyTargets().timed && !plank.rows[0].copyTargets().completed)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let sets = try decoder.decode([LiftSet].self, from: encoder.encode(plank.sets))
        precondition(DraftMove.make(sets, suggestion: nil)[0].sets == plank.sets)
        plank.rows[1].reps = "86401"
        precondition(!plank.rows[1].valid)
        let now = ContinuousClock.now
        var rows = [DraftSet(reps: "30", timed: true, weight: "12", unit: "kg"),
                    DraftSet(reps: "30", timed: true)]
        for invalid in [DraftSet(reps: "30"), DraftSet(timed: true), DraftSet(reps: "0", timed: true),
                        DraftSet(reps: "86401", timed: true), DraftSet(reps: "1", timed: true, completed: true)] {
            precondition(SetCountdown(invalid, at: now) == nil)
        }
        var timer = SetCountdown(rows[0], at: now)!
        precondition(!timer.complete(&rows))
        timer.pause(at: now + .milliseconds(5500))
        timer.refresh(at: now + .seconds(60))
        precondition(timer.remaining(at: now + .seconds(60)) == 25)
        timer.resume(at: now + .seconds(60))
        timer.stop(at: now + .milliseconds(62500))
        precondition(timer.seconds == "8" && !rows[0].completed)
        timer.seconds = "0"
        precondition(!timer.complete(&rows))
        timer.seconds = "9"
        rows.swapAt(0, 1)
        precondition(timer.complete(&rows) && !timer.complete(&rows))
        precondition(rows[1].completed && rows[1].reps == "9" && rows[1].weight == "12"
                     && rows[1].unit == "kg" && rows[1].rir == nil && !rows[0].completed)

        var cancelled = SetCountdown(rows[0], at: now)!
        cancelled.cancel()
        cancelled.refresh(at: now + .seconds(90))
        precondition(!cancelled.complete(&rows) && rows[0].reps == "30")
        var paused = SetCountdown(rows[0], at: now)!
        paused.pause(at: now + .milliseconds(2700))
        paused.stop(at: now + .seconds(60))
        precondition(paused.seconds == "2")
        paused.cancel()
        precondition(!paused.complete(&rows) && !rows[0].completed)

        var expired = SetCountdown(rows[0], at: now)!
        expired.refresh(at: now + .seconds(90))
        precondition(expired.seconds == "30" && !rows[0].completed)
        expired.seconds = "29"
        expired.refresh(at: now + .seconds(91))
        var replacement = [rows[0].copyTargets()]
        precondition(!expired.complete(&replacement))
        precondition(expired.complete(&rows) && rows[0].reps == "29" && rows[0].weight.isEmpty)
        print("Workout set checks passed")
    }
}
