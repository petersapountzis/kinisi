-- Keep incomplete sets nullable so prepared exercises are not treated as logged work.
CREATE TABLE sets_new (
  id INTEGER PRIMARY KEY,
  workout_id INTEGER NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
  position INTEGER NOT NULL,
  exercise TEXT NOT NULL,
  reps INTEGER,
  weight REAL,
  unit TEXT NOT NULL,
  completed INTEGER NOT NULL DEFAULT 1 CHECK (completed IN (0, 1)),
  exercise_id TEXT
);
INSERT INTO sets_new(id, workout_id, position, exercise, reps, weight, unit, exercise_id)
SELECT id, workout_id, position, exercise, reps, weight, unit, exercise_id FROM sets;
DROP TABLE sets;
ALTER TABLE sets_new RENAME TO sets;
CREATE INDEX sets_exercise_id ON sets(exercise_id) WHERE exercise_id IS NOT NULL;
