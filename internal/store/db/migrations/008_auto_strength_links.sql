CREATE TABLE automatic_strength_links (
 workout_id INTEGER PRIMARY KEY REFERENCES workouts(id) ON DELETE CASCADE,
 activity_id INTEGER NOT NULL UNIQUE REFERENCES garmin_activities(id) ON DELETE CASCADE
);
