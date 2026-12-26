-- NULL tracks repetitions. Zero reserves a timed set with no target yet.
ALTER TABLE sets ADD COLUMN duration_seconds INTEGER;
