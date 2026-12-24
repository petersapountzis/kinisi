-- name: GetGarminSyncState :one
SELECT last_success, last_full_success FROM garmin_sync_state WHERE id = 1;

-- name: SetGarminSyncState :exec
INSERT INTO garmin_sync_state (id, last_success, last_full_success) VALUES (1, ?, ?)
ON CONFLICT(id) DO UPDATE SET last_success=excluded.last_success, last_full_success=excluded.last_full_success;
