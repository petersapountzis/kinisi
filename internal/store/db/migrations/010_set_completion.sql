ALTER TABLE sets ADD COLUMN completed INTEGER NOT NULL DEFAULT 1 CHECK (completed IN (0, 1));
UPDATE sets SET completed = 0 WHERE reps IS NULL OR weight IS NULL;
