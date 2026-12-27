package mobile

import (
	"context"
	"database/sql"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/petersapountzis/kinisi/internal/training"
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
        INSERT INTO routines(title,notes,targets) VALUES('Legs','','[{"exercise":"Squat","unit":"lb","reps":5,"weight":10,"completed":false}]');
        INSERT INTO workouts(date,title) VALUES('2026-01-02','Original')`)
	if err = e.Export(backup); err != nil {
		t.Fatal(err)
	}
	exec(live, "UPDATE workouts SET title='Recent'; DELETE FROM routines; DELETE FROM planned_sessions; DELETE FROM garmin_activities")
	for name, mutation := range map[string]string{
		"overflow recap reps":      "INSERT INTO sets(workout_id,position,exercise,reps,weight,unit,completed) SELECT id,0,'Squat',5000000000000000000,0,'lb',1 FROM workouts UNION ALL SELECT id,1,'Squat',5000000000000000000,0,'lb',1 FROM workouts",
		"overflow recap time":      "INSERT INTO sets(workout_id,position,exercise,duration_seconds,unit,completed) SELECT id,0,'Plank',5000000000000000000,'lb',1 FROM workouts UNION ALL SELECT id,1,'Plank',5000000000000000000,'lb',1 FROM workouts",
		"null routine targets":     "UPDATE routines SET targets='null'",
		"invalid reps":             "INSERT INTO sets(workout_id,position,exercise,reps,unit) SELECT id,0,'Squat','oops','lb' FROM workouts",
		"null targets":             "UPDATE planned_sessions SET targets='null'",
		"missing completed":        `UPDATE planned_sessions SET targets='[{"exercise":"Squat","unit":"lb","reps":5}]'`,
		"overflow weight":          "INSERT INTO sets(workout_id,position,exercise,reps,weight,unit,completed) SELECT id,0,'Squat',5,1e100,'lb',1 FROM workouts",
		"overflow reps product":    "INSERT INTO sets(workout_id,position,exercise,reps,weight,unit,completed) SELECT id,0,'Squat',5,2e18,'lb',1 FROM workouts",
		"overflow kilograms":       "INSERT INTO sets(workout_id,position,exercise,reps,weight,unit,completed) SELECT id,0,'Squat',1,5e18,'kg',1 FROM workouts",
		"overflow per hand":        "INSERT INTO sets(workout_id,position,exercise,reps,weight,unit,completed) SELECT id,0,'DB Bench',1,5e18,'lb',1 FROM workouts",
		"overflow volume total":    "INSERT INTO sets(workout_id,position,exercise,reps,weight,unit,completed) SELECT id,0,'Squat',1,5e18,'lb',1 FROM workouts UNION ALL SELECT id,1,'Squat',1,5e18,'lb',1 FROM workouts",
		"overflow average HR":      "UPDATE garmin_activities SET average_hr=1e100",
		"overflow peak HR":         "UPDATE garmin_activities SET max_hr=-1e100",
		"overflow elevation feet":  "UPDATE garmin_activities SET elevation_gain_m=3e18",
		"overflow pace":            "UPDATE garmin_activities SET duration_s=1e18, distance_m=1",
		"overflow duration":        "UPDATE garmin_activities SET duration_s=1e100",
		"overflow total":           "UPDATE garmin_activities SET duration_s=3e20; INSERT INTO garmin_activities(id,name,activity_type,started_local,started_gmt,duration_s) SELECT 43,name,activity_type,started_local,started_gmt,duration_s FROM garmin_activities",
		"invalid targets":          "UPDATE planned_sessions SET targets='oops'",
		"invalid distance":         "UPDATE garmin_activities SET distance_m='oops'",
		"infinite distance":        "UPDATE garmin_activities SET distance_m=1e999",
		"negative infinite weight": "INSERT INTO sets(workout_id,position,exercise,reps,weight,unit) SELECT id,0,'Squat',5,-1e999,'lb' FROM workouts",
		"infinite protein":         "INSERT INTO food_entries(date,description,protein_g) VALUES('2026-01-02','Lunch',1e999)",
	} {
		t.Run(name, func(t *testing.T) {
			bad := filepath.Join(t.TempDir(), "bad.db")
			data, err := os.ReadFile(backup)
			if err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(bad, data, 0600); err != nil {
				t.Fatal(err)
			}
			exec(bad, mutation)
			if preview, err := e.StageRestore(bad); err == nil || preview != "" {
				t.Fatalf("unexpected preview %q, error %v", preview, err)
			}
			if e.Restore(recovery) == nil {
				t.Fatal("restored unreadable records")
			}
			check(e, "Recent")
		})
	}
	stage := func() {
		t.Helper()
		preview, err := e.StageRestore(backup)
		if err != nil || preview != "Workouts: 1, activities: 1, plans: 1, routines: 1" {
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
	for route, expected := range map[string]string{"routines": "Legs", "plans": "Race", "activities": "Morning"} {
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

// SyncProvider and Request both hold a read lock for their entire operation.
// A write completing under that lock must make it into the recovery snapshot.
func TestRestoreWaitsForPendingOperation(t *testing.T) {
	dir := t.TempDir()
	e, err := Open(filepath.Join(dir, "live.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	backup := filepath.Join(dir, "empty.db")
	recovery := filepath.Join(dir, "recovery.db")
	if err = e.Export(backup); err != nil {
		t.Fatal(err)
	}
	if _, err = e.StageRestore(backup); err != nil {
		t.Fatal(err)
	}

	e.mu.RLock()
	done := make(chan error, 1)
	go func() { done <- e.Restore(recovery) }()
	deadline := time.Now().Add(5 * time.Second)
	for e.mu.TryRLock() {
		e.mu.RUnlock()
		if time.Now().After(deadline) {
			e.mu.RUnlock()
			t.Fatal("restore never waited for pending operation")
		}
		runtime.Gosched()
	}
	err = e.db.Save(context.Background(), &training.Workout{Date: "2026-01-02", Title: "Pending", Sets: []training.Set{{Exercise: "Bench", Unit: "lb"}}})
	e.mu.RUnlock()
	if err != nil {
		t.Fatal(err)
	}
	if err = <-done; err != nil {
		t.Fatal(err)
	}
	old, err := Open(recovery)
	if err != nil {
		t.Fatal(err)
	}
	defer old.Close()
	const route = "/api/workouts?from=2026-01-01&to=2026-12-31"
	if body, err := old.Request("GET", route, ""); err != nil || !strings.Contains(body, "Pending") {
		t.Fatalf("recovery: %s %v", body, err)
	}
	if body, err := e.Request("GET", route, ""); err != nil || strings.Contains(body, "Pending") {
		t.Fatalf("restored: %s %v", body, err)
	}
}

func TestRestoreRoutineSequence(t *testing.T) {
	dir := t.TempDir()
	live := filepath.Join(dir, "live.db")
	backup := filepath.Join(dir, "backup.db")
	e, err := Open(live)
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	conn, err := sql.Open("sqlite", live)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	const insert = `INSERT INTO routines(title,notes,targets) VALUES('Legs','','[{"exercise":"Squat","unit":"lb","reps":5,"completed":false}]')`
	if _, err = conn.Exec(insert + "; DELETE FROM routines"); err != nil {
		t.Fatal(err)
	}
	if err = e.Export(backup); err != nil {
		t.Fatal(err)
	}
	if _, err = conn.Exec(insert); err != nil {
		t.Fatal(err)
	}
	if _, err = e.StageRestore(backup); err != nil {
		t.Fatal(err)
	}
	if err = e.Restore(filepath.Join(dir, "recovery.db")); err != nil {
		t.Fatal(err)
	}
	var id int64
	if err = conn.QueryRow(insert + " RETURNING id").Scan(&id); err != nil {
		t.Fatal(err)
	}
	if id != 2 {
		t.Fatalf("next routine ID = %d, want 2 from backup", id)
	}
}
