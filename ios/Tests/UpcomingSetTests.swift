// swiftc ios/Kinisi/{Models,RestAttributes}.swift ios/Tests/UpcomingSetTests.swift -o /tmp/upcoming-tests && /tmp/upcoming-tests
import Foundation

@main
struct UpcomingSetTests {
    static func main() {
        var workout = Workout(id: 42, date: Day.key(), title: "Upper", sets: [
            LiftSet(exercise: "Bench", reps: 5, weight: 50, completed: true),
            LiftSet(exercise: "Bench", weight: 55),
            LiftSet(exercise: "Plank", durationSeconds: 30),
            LiftSet(exercise: "Bench", reps: 6)
        ])
        let initial = workout.upcomingSet!
        precondition(initial.number == 2 && initial.reps == nil)
        workout.sets[1].reps = 12
        precondition(workout.upcomingSet?.key == initial.key && workout.upcomingSet?.reps == 12)
        workout.sets[1].completed = true
        let timed = workout.upcomingSet!
        precondition(timed.number == 1 && timed.target.contains("30s") && timed.seconds == 30)
        workout.sets[2].completed = true
        let last = workout.upcomingSet!
        precondition(last.number == 1 && last.key != initial.key && last.reps == 6)
        workout.id += 1
        precondition(workout.upcomingSet?.key != last.key)
        workout.sets[3].completed = true
        precondition(workout.upcomingSet == nil)
    }
}
