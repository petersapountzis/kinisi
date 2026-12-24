-- name: UpsertGarminActivity :exec
INSERT INTO garmin_activities (id, name, activity_type, started_local, started_gmt, distance_m, duration_s, average_hr, max_hr, elevation_gain_m)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(id) DO UPDATE SET name=excluded.name, activity_type=excluded.activity_type, started_local=excluded.started_local, started_gmt=excluded.started_gmt, distance_m=excluded.distance_m, duration_s=excluded.duration_s, average_hr=excluded.average_hr, max_hr=excluded.max_hr, elevation_gain_m=excluded.elevation_gain_m;

-- name: ListGarminActivities :many
SELECT * FROM garmin_activities WHERE started_local >= ? AND started_local < ? ORDER BY started_local, id;

-- name: UpdateGarminNotes :execresult
UPDATE garmin_activities SET notes = ? WHERE id = ?;
