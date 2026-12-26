-- name: UpsertGarminActivity :exec
INSERT INTO garmin_activities (id, name, activity_type, started_local, started_gmt, distance_m, duration_s, average_hr, max_hr, elevation_gain_m)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(id) DO UPDATE SET name=excluded.name, activity_type=excluded.activity_type, started_local=excluded.started_local, started_gmt=excluded.started_gmt, distance_m=excluded.distance_m, duration_s=excluded.duration_s, average_hr=excluded.average_hr, max_hr=excluded.max_hr, elevation_gain_m=excluded.elevation_gain_m;

-- name: ListGarminActivities :many
SELECT * FROM garmin_activities WHERE started_local >= ? AND started_local < ? ORDER BY started_local, id;

-- name: UpdateGarminNotes :execresult
UPDATE garmin_activities SET notes = ? WHERE id = ?;

-- name: ClearAmbiguousAutomaticStrength :exec
UPDATE workouts SET garmin_activity_id = NULL
WHERE EXISTS (
 SELECT 1 FROM automatic_strength_links AS auto
 WHERE auto.workout_id = workouts.id AND auto.activity_id = workouts.garmin_activity_id
 AND ((SELECT count(*) FROM workouts AS other WHERE other.date = workouts.date) != 1
   OR EXISTS (
       SELECT 1 FROM garmin_activities AS a JOIN garmin_activities AS original ON original.id = auto.activity_id
       WHERE substr(a.started_local, 1, 10) = workouts.date AND a.id != original.id
         AND lower(a.activity_type) IN ('strength_training', 'fitness_equipment')
         AND NOT coalesce((
           (a.id >> 51) != (original.id >> 51) AND a.activity_type = original.activity_type
           AND length(a.started_local) >= 19 AND length(original.started_local) >= 19
           AND abs(unixepoch(a.started_local) - unixepoch(original.started_local)) <= 120
           AND min(a.duration_s, original.duration_s) > 0
           AND abs(a.duration_s - original.duration_s) <= min(120, 0.05 * min(a.duration_s, original.duration_s))
           AND (a.distance_m IS NULL OR original.distance_m IS NULL
                OR abs(a.distance_m - original.distance_m) <= 0.05 * min(a.distance_m, original.distance_m))
         ), 0))
   OR NOT EXISTS (SELECT 1 FROM garmin_activities AS a WHERE a.id = auto.activity_id
       AND substr(a.started_local, 1, 10) = workouts.date
       AND lower(a.activity_type) IN ('strength_training', 'fitness_equipment')))
);

-- name: DeleteStaleAutomaticStrength :exec
DELETE FROM automatic_strength_links
WHERE NOT EXISTS (SELECT 1 FROM workouts WHERE workouts.id = automatic_strength_links.workout_id
                  AND workouts.garmin_activity_id = automatic_strength_links.activity_id);

-- name: FindAutomaticStrengthLinks :exec
INSERT OR IGNORE INTO automatic_strength_links (workout_id, activity_id)
SELECT w.id, a.id FROM workouts AS w JOIN garmin_activities AS a ON substr(a.started_local, 1, 10) = w.date
WHERE w.garmin_activity_id IS NULL
  AND lower(a.activity_type) IN ('strength_training', 'fitness_equipment')
  AND (SELECT count(*) FROM workouts AS other WHERE other.date = w.date) = 1
  AND (SELECT count(*) FROM garmin_activities AS candidate WHERE substr(candidate.started_local, 1, 10) = w.date
       AND lower(candidate.activity_type) IN ('strength_training', 'fitness_equipment')) = 1
  AND NOT EXISTS (SELECT 1 FROM workouts AS linked WHERE linked.garmin_activity_id = a.id);

-- name: ApplyAutomaticStrengthLinks :exec
UPDATE workouts SET garmin_activity_id = (SELECT activity_id FROM automatic_strength_links WHERE workout_id = workouts.id)
WHERE garmin_activity_id IS NULL AND EXISTS (SELECT 1 FROM automatic_strength_links WHERE workout_id = workouts.id);
