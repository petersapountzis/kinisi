-- name: CreatePlan :execresult
INSERT INTO planned_sessions (date, title, kind, status, notes) VALUES (?, ?, ?, ?, ?);

-- name: UpdatePlan :execresult
UPDATE planned_sessions SET date = ?, title = ?, kind = ?, status = ?, notes = ? WHERE id = ?;

-- name: DeletePlan :execresult
DELETE FROM planned_sessions WHERE id = ?;

-- name: ListPlans :many
SELECT id, date, title, kind, status, notes FROM planned_sessions WHERE date >= ? AND date <= ? ORDER BY date, id;
