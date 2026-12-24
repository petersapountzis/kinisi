CREATE TABLE planned_sessions (
 id INTEGER PRIMARY KEY,
 date TEXT NOT NULL,
 title TEXT NOT NULL,
 kind TEXT NOT NULL CHECK(kind IN ('run','strength')),
 status TEXT NOT NULL CHECK(status IN ('planned','completed','skipped')),
 notes TEXT NOT NULL DEFAULT ''
);
CREATE INDEX planned_sessions_date ON planned_sessions(date);
