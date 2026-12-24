CREATE TABLE garmin_activities (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  activity_type TEXT NOT NULL,
  started_local TEXT NOT NULL,
  started_gmt TEXT NOT NULL,
  distance_m REAL,
  duration_s REAL,
  average_hr REAL,
  max_hr REAL,
  elevation_gain_m REAL,
  notes TEXT NOT NULL DEFAULT ''
);
CREATE INDEX garmin_activities_started_local ON garmin_activities(started_local);
