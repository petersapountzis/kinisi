CREATE TABLE garmin_sync_state (
 id INTEGER PRIMARY KEY CHECK(id = 1),
 last_success TEXT NOT NULL,
 last_full_success TEXT NOT NULL
);
