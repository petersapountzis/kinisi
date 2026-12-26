// swiftc ios/Kinisi/{Models,WorkoutEditor}.swift ios/Tests/WorkoutSetTests.swift -o /tmp/kinisi-set-tests && /tmp/kinisi-set-tests
import Foundation

@main
struct WorkoutSetTests {
    static func main() throws {
        let first = LiftSet(exercise: "Bench", reps: 10, weight: 100, completed: true, rir: 3)
        let last = LiftSet(exercise: "Bench", reps: 8, weight: 110, completed: true, rir: 1)
        let blank = LiftSet(exercise: "Bench")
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
        print("Workout set checks passed")
    }
}
