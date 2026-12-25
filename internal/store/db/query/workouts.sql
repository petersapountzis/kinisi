-- name: CreateWorkout :execresult
INSERT INTO workouts (date, title, garmin_activity_id) VALUES (?, ?, ?);

-- name: UpdateWorkout :execresult
UPDATE workouts SET date = ?, title = ?, garmin_activity_id = ? WHERE id = ?;

-- name: DeleteWorkout :execresult
DELETE FROM workouts WHERE id = ?;

-- name: DeleteWorkoutSets :exec
DELETE FROM sets WHERE workout_id = ?;

-- name: AddSet :exec
INSERT INTO sets (workout_id, position, exercise, reps, weight, unit, completed, exercise_id, rir) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);

-- name: ListWorkoutSets :many
SELECT w.id, w.date, w.title, w.garmin_activity_id, s.exercise, s.exercise_id, s.reps, s.weight, s.unit, s.completed, s.rir
FROM workouts w LEFT JOIN sets s ON s.workout_id = w.id
WHERE w.date >= ? AND w.date <= ?
ORDER BY w.date, w.id, s.position;
