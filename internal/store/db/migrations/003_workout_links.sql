ALTER TABLE workouts ADD COLUMN garmin_activity_id INTEGER REFERENCES garmin_activities(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX workouts_garmin_activity_id ON workouts(garmin_activity_id) WHERE garmin_activity_id IS NOT NULL;
