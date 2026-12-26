-- name: CreatePlan :execresult
INSERT INTO planned_sessions (date, title, kind, status, notes, targets) VALUES (?, ?, ?, ?, ?, ?);

-- name: UpdatePlan :execresult
UPDATE planned_sessions SET date = ?, title = ?, kind = ?, status = ?, notes = ?, targets = ? WHERE id = ?;

-- name: DeletePlan :execresult
DELETE FROM planned_sessions WHERE id = ?;

-- name: ListPlans :many
SELECT id, date, title, kind, status, notes, targets FROM planned_sessions WHERE date >= ? AND date <= ? ORDER BY date, id;

-- name: ConsumeStrengthPlan :execresult
DELETE FROM planned_sessions WHERE id = ? AND kind = 'strength' AND status = 'planned';
