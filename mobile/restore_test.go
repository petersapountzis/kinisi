package mobile

import (
	"database/sql"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRestore(t *testing.T) {
	dir := t.TempDir()
	live := filepath.Join(dir, "live.db")
	backup := filepath.Join(dir, "backup.db")
	recovery := filepath.Join(dir, "recovery.db")
	e, err := Open(live)
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	exec := func(path, query string) {
		db, err := sql.Open("sqlite", path)
		if err != nil {
			t.Fatal(err)
		}
		defer db.Close()
		if _, err = db.Exec(query); err != nil {
			t.Fatal(err)
		}
	}
	check := func(engine *Engine, title string) {
		t.Helper()
		body, err := engine.Request("GET", "/api/workouts?from=2026-01-01&to=2026-12-31", "")
		if err != nil || strings.Count(body, "\"title\"") != 1 || !strings.Contains(body, title) {
			t.Fatalf("%s %v", body, err)
		}
	}
	exec(live, `PRAGMA journal_mode=WAL;
        INSERT INTO garmin_activities(id,name,activity_type,started_local,started_gmt)
        VALUES(42,'Morning','running','2026-01-02 09:00:00','2026-01-02 09:00:00');
        INSERT INTO planned_sessions(date,title,kind,status) VALUES('2026-01-03','Race','run','planned');
        INSERT INTO workouts(date,title) VALUES('2026-01-02','Original')`)
	if err = e.Export(backup); err != nil {
		t.Fatal(err)
	}
	exec(live, "UPDATE workouts SET title='Recent'; DELETE FROM planned_sessions; DELETE FROM garmin_activities")
	stage := func() {
		t.Helper()
		preview, err := e.StageRestore(backup)
		if err != nil || preview != "Workouts: 1, activities: 1, plans: 1" {
			t.Fatalf("%q %v", preview, err)
		}
		check(e, "Recent")
	}
	stage()
	e.CancelRestore()
	if e.Restore(recovery) == nil {
		t.Fatal("restored after cancellation")
	}
	stage()
	if e.Restore(backup) == nil {
		t.Fatal("overwrote existing recovery destination")
	}
	check(e, "Recent")
	stage()
	exec(live, "CREATE TRIGGER fail BEFORE INSERT ON workouts BEGIN SELECT RAISE(ABORT,'simulated failure'); END")
	if err = e.Restore(recovery); err == nil || !strings.Contains(err.Error(), "simulated failure") {
		t.Fatal(err)
	}
	check(e, "Recent")
	exec(live, "DROP TRIGGER fail")
	stage()
	if err = os.Remove(backup); err != nil {
		t.Fatal(err)
	}
	if err = e.Restore(filepath.Join(dir, "second.db")); err != nil {
		t.Fatal(err)
	}
	check(e, "Original")
	for route, expected := range map[string]string{"plans": "Race", "activities": "Morning"} {
		body, err := e.Request("GET", "/api/"+route+"?from=2026-01-01&to=2026-12-31", "")
		if err != nil || !strings.Contains(body, expected) {
			t.Fatalf("%s %v", body, err)
		}
	}
	old, err := Open(filepath.Join(dir, "second.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer old.Close()
	check(old, "Recent")
	for name, query := range map[string]string{
		"unrelated": "CREATE TABLE other(id INTEGER); PRAGMA user_version=13",
		"newer":     "PRAGMA user_version=999",
		"foreign":   "PRAGMA foreign_keys=OFF; INSERT INTO automatic_strength_links VALUES(999,999)",
		"missing":   "DROP TABLE food_entries",
		"corrupt":   "",
	} {
		path := filepath.Join(dir, name)
		if name != "unrelated" {
			if err = e.Export(path); err != nil {
				t.Fatal(err)
			}
		}
		if query != "" {
			exec(path, query)
		} else if err = os.WriteFile(path, []byte("broken"), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err = e.StageRestore(path); err == nil {
			t.Fatal(name)
		}
		check(e, "Original")
	}
	legacy := filepath.Join(dir, "legacy.db")
	script, err := os.ReadFile("../internal/store/db/migrations/001_initial.sql")
	if err != nil {
		t.Fatal(err)
	}
	exec(legacy, string(script)+"PRAGMA user_version=1; INSERT INTO workouts VALUES(1,'2026-01-02','Legacy')")
	if _, err = e.StageRestore(legacy); err != nil {
		t.Fatal(err)
	}
	if err = e.Restore(filepath.Join(dir, "third.db")); err != nil {
		t.Fatal(err)
	}
	check(e, "Legacy")
	exec(legacy, "INSERT INTO workouts VALUES(2,'2026-01-02','Still legacy')")
}
