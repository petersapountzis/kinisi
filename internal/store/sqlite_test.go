package store

import (
	"context"
	"database/sql"
	"errors"
	"path/filepath"
	"testing"

	"github.com/petersapountzis/kinisi/internal/training"
)

func TestWorkoutPersistence(t *testing.T) {
	path := filepath.Join(t.TempDir(), "kinisi.db")
	ctx := context.Background()
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	w := training.Workout{Date: "2026-12-23", Title: "Upper", Sets: []training.Set{{Exercise: "Bench", Reps: 5, Weight: 135, Unit: "lb"}, {Exercise: "Bench", Reps: 6, Weight: 60, Unit: "kg"}}}
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	if err = db.Close(); err != nil {
		t.Fatal(err)
	}
	db, err = Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	got, err := db.List(ctx, "2026-12-21", "2026-12-27")
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 1 || len(got[0].Sets) != 2 || got[0].Sets[1].Unit != "kg" {
		t.Fatalf("unexpected persisted workout: %+v", got)
	}
	w.Title = "Full body"
	w.Sets = w.Sets[:1]
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	got, err = db.List(ctx, "2026-12-21", "2026-12-27")
	if err != nil || len(got) != 1 || got[0].Title != "Full body" || len(got[0].Sets) != 1 {
		t.Fatalf("update: %+v %v", got, err)
	}
	if err = db.Delete(ctx, w.ID); err != nil {
		t.Fatal(err)
	}
	if err = db.Delete(ctx, w.ID); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("missing delete: %v", err)
	}
}

func TestMigrateExistingDatabase(t *testing.T) {
	path := filepath.Join(t.TempDir(), "existing.db")
	legacy, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	_, err = legacy.Exec(`CREATE TABLE workouts (id INTEGER PRIMARY KEY, date TEXT NOT NULL, title TEXT NOT NULL); CREATE TABLE sets (id INTEGER PRIMARY KEY, workout_id INTEGER NOT NULL REFERENCES workouts(id) ON DELETE CASCADE, position INTEGER NOT NULL, exercise TEXT NOT NULL, reps INTEGER NOT NULL, weight REAL NOT NULL, unit TEXT NOT NULL); INSERT INTO workouts(id,date,title) VALUES(1,'2026-12-23','Existing'); INSERT INTO sets(workout_id,position,exercise,reps,weight,unit) VALUES(1,0,'Squat',5,100,'lb');`)
	if err != nil {
		t.Fatal(err)
	}
	legacy.Close()
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	got, err := db.List(context.Background(), "2026-12-01", "2026-12-31")
	if err != nil || len(got) != 1 || got[0].Title != "Existing" || len(got[0].Sets) != 1 {
		t.Fatalf("legacy data: %+v %v", got, err)
	}
	var version int
	if err = db.db.QueryRow("PRAGMA user_version").Scan(&version); err != nil || version != 8 {
		t.Fatalf("migration version: %d %v", version, err)
	}
}

func TestExerciseIDsAndCustomNames(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	id := "1000"
	w := training.Workout{Date: "2026-12-23", Title: "Upper", Sets: []training.Set{{Exercise: "wrong name", ExerciseID: &id, Reps: 8, Weight: 0, Unit: "lb"}, {Exercise: "My custom movement", Reps: 8, Weight: 10, Unit: "lb"}}}
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	got, err := db.List(ctx, w.Date, w.Date)
	if err != nil || len(got) != 1 || got[0].Sets[0].ExerciseID == nil || *got[0].Sets[0].ExerciseID != id || got[0].Sets[0].Exercise != "Floor Dips" || got[0].Sets[1].ExerciseID != nil || got[0].Sets[1].Exercise != "My custom movement" {
		t.Fatalf("exercise identity: %+v %v", got, err)
	}
	bad := "not-in-catalog"
	w.Sets[0].ExerciseID = &bad
	if err = db.Save(ctx, &w); err == nil {
		t.Fatal("unknown exercise ID accepted")
	}
}

func TestEmptyWorkoutCanBeSavedAndUpdated(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "draft.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	workout := training.Workout{Date: "2026-12-24", Title: "Upper"}
	if err := db.Save(ctx, &workout); err != nil {
		t.Fatal(err)
	}
	got, err := db.List(ctx, workout.Date, workout.Date)
	if err != nil || len(got) != 1 || got[0].Sets == nil || len(got[0].Sets) != 0 {
		t.Fatalf("empty workout: %+v, %v", got, err)
	}
	workout.Sets = []training.Set{{Exercise: "Bench", Reps: 8, Weight: 50, Unit: "lb"}}
	if err := db.Save(ctx, &workout); err != nil {
		t.Fatal(err)
	}
	got, err = db.List(ctx, workout.Date, workout.Date)
	if err != nil || len(got) != 1 || len(got[0].Sets) != 1 || got[0].Sets[0].Exercise != "Bench" {
		t.Fatalf("updated workout: %+v, %v", got, err)
	}
}
