ALTER TABLE sets ADD COLUMN exercise_id TEXT;
CREATE INDEX sets_exercise_id ON sets(exercise_id) WHERE exercise_id IS NOT NULL;
