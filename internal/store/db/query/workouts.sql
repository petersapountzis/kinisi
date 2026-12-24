-- name: CreateWorkout :execresult
INSERT INTO workouts (date, title) VALUES (?, ?);

-- name: UpdateWorkout :execresult
UPDATE workouts SET date = ?, title = ? WHERE id = ?;

-- name: DeleteWorkout :execresult
DELETE FROM workouts WHERE id = ?;

-- name: DeleteWorkoutSets :exec
DELETE FROM sets WHERE workout_id = ?;

-- name: AddSet :exec
INSERT INTO sets (workout_id, position, exercise, reps, weight, unit) VALUES (?, ?, ?, ?, ?, ?);

-- name: ListWorkoutSets :many
SELECT w.id, w.date, w.title, s.exercise, s.reps, s.weight, s.unit
FROM workouts w JOIN sets s ON s.workout_id = w.id
WHERE w.date >= ? AND w.date <= ?
ORDER BY w.date, w.id, s.position;
