-- name: CreateFood :execresult
INSERT INTO food_entries (date, description, protein_g) VALUES (?, ?, ?);

-- name: UpdateFood :execresult
UPDATE food_entries SET date = ?, description = ?, protein_g = ? WHERE id = ?;

-- name: DeleteFood :execresult
DELETE FROM food_entries WHERE id = ?;

-- name: ListFood :many
SELECT id, date, description, protein_g FROM food_entries WHERE date >= ? AND date <= ? ORDER BY date, id;
