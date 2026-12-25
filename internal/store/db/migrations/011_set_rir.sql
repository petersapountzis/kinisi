-- Reps in reserve. NULL means unrecorded, zero is failure, five means 5+.
ALTER TABLE sets ADD COLUMN rir INTEGER CHECK (rir BETWEEN 0 AND 5);
