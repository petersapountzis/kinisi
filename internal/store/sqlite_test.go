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
	w := training.Workout{Date: "2026-12-23", Title: "Upper", Sets: []training.Set{{Exercise: "Bench", Reps: ptr(5), Weight: ptr(float64(135)), Unit: "lb"}, {Exercise: "Bench", Reps: ptr(6), Weight: ptr(float64(60)), Unit: "kg"}}}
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
	if err != nil || len(got) != 1 || got[0].Title != "Existing" || len(got[0].Sets) != 1 || got[0].Sets[0].Completed == nil || !*got[0].Sets[0].Completed || got[0].Sets[0].RIR != nil {
		t.Fatalf("legacy data: %+v %v", got, err)
	}
	var version int
	if err = db.db.QueryRow("PRAGMA user_version").Scan(&version); err != nil || version != 15 {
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
	w := training.Workout{Date: "2026-12-23", Title: "Upper", Sets: []training.Set{{Exercise: "wrong name", ExerciseID: &id, Reps: ptr(8), Weight: ptr(float64(0)), Unit: "lb"}, {Exercise: "My custom movement", Reps: ptr(8), Weight: ptr(float64(10)), Unit: "lb"}}}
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
	workout.Sets = []training.Set{{Exercise: "Bench", Reps: ptr(8), Weight: ptr(float64(50)), Unit: "lb"}}
	if err := db.Save(ctx, &workout); err != nil {
		t.Fatal(err)
	}
	got, err = db.List(ctx, workout.Date, workout.Date)
	if err != nil || len(got) != 1 || len(got[0].Sets) != 1 || got[0].Sets[0].Exercise != "Bench" {
		t.Fatalf("updated workout: %+v, %v", got, err)
	}
}

func ptr[T any](v T) *T { return &v }

func TestPreparedAndCompletedSetsRoundTrip(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "prepared.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	w := training.Workout{Date: "2026-12-24", Title: "Upper", Sets: []training.Set{
		{Exercise: "Bench", Unit: "lb"},
		{Exercise: "Bench", Reps: ptr(8), Weight: ptr(float64(50)), Unit: "lb", Completed: ptr(false)},
		{Exercise: "Bench", Reps: ptr(8), Weight: ptr(float64(0)), Unit: "lb"},
	}}
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	got, err := db.List(ctx, w.Date, w.Date)
	if err != nil || len(got) != 1 || len(got[0].Sets) != 3 {
		t.Fatalf("round trip: %+v %v", got, err)
	}
	sets := got[0].Sets
	if sets[0].Reps != nil || sets[0].Weight != nil || sets[1].Reps == nil || *sets[1].Reps != 8 || sets[1].Weight == nil || *sets[1].Weight != 50 || sets[1].Completed == nil || *sets[1].Completed || sets[2].Weight == nil || *sets[2].Weight != 0 {
		t.Fatalf("values: %+v", sets)
	}
	sets[0].Reps = ptr(10)
	sets[0].Weight = ptr(float64(50))
	got[0].Sets = sets
	if err = db.Save(ctx, &got[0]); err != nil {
		t.Fatal(err)
	}
	again, err := db.List(ctx, w.Date, w.Date)
	if err != nil || *again[0].Sets[0].Weight != 50 || again[0].Sets[1].Weight == nil || *again[0].Sets[1].Weight != 50 || *again[0].Sets[1].Completed {
		t.Fatalf("update: %+v %v", again, err)
	}
}

func TestCompletedSetRequiresBothValues(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "invalid.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	workout := training.Workout{Date: "2026-12-24", Title: "Upper", Sets: []training.Set{{Exercise: "Bench", Reps: ptr(8), Unit: "lb", Completed: ptr(true)}}}
	if err = db.Save(ctx, &workout); err == nil {
		t.Fatal("expected completed set without weight to be rejected")
	}
}

func TestVersionNineSetCompletion(t *testing.T) {
	for _, variant := range []string{"missing", "present"} {
		t.Run(variant, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "v9.db")
			db, err := Open(path)
			if err != nil {
				t.Fatal(err)
			}
			script := `INSERT INTO workouts(id,date,title) VALUES(1,'2026-12-23','Existing');
				INSERT INTO sets(workout_id,position,exercise,reps,weight,unit,completed)
				VALUES (1,0,'Squat',5,100,'lb',1),(1,1,'Squat',NULL,NULL,'lb',0),(1,2,'Squat',5,100,'lb',0);
				ALTER TABLE sets DROP COLUMN rir;
				ALTER TABLE sets DROP COLUMN duration_seconds;
				ALTER TABLE sets DROP COLUMN starts_card;
				ALTER TABLE workouts DROP COLUMN notes;
				ALTER TABLE planned_sessions DROP COLUMN targets;
				DROP TABLE routines;
				PRAGMA user_version = 9;`
			if variant == "missing" {
				script += "ALTER TABLE sets DROP COLUMN completed;"
			}
			if _, err = db.db.Exec(script); err != nil {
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
			got, err := db.List(context.Background(), "2026-12-21", "2026-12-27")
			if err != nil || len(got) != 1 || len(got[0].Sets) != 3 {
				t.Fatalf("workouts: %v, %v", got, err)
			}
			for i, want := range []bool{true, false, variant == "missing"} {
				if got[0].Sets[i].StartsCard {
					t.Errorf("legacy set %d acquired a card boundary", i)
				}
				if done := got[0].Sets[i].Completed; done == nil || *done != want {
					t.Errorf("set %d: expected completed=%t", i, want)
				}
			}
		})
	}
}

func TestOptionalRIR(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "rir.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	w := training.Workout{Date: "2026-12-24", Title: "Upper", Sets: []training.Set{{Exercise: "Bench", Weight: ptr(185.0), Unit: "lb", Reps: ptr(8)}}}
	for _, n := range []int{0, 5, 2, -1, 6} {
		w.Sets[0].RIR = ptr(n)
		err = db.Save(ctx, &w)
		if n < 0 || n > 5 {
			if err == nil {
				t.Fatalf("accepted rir=%d", n)
			}
			continue
		}
		if err != nil {
			t.Fatal(err)
		}
		got, err := db.List(ctx, w.Date, w.Date)
		if err != nil || len(got) != 1 || len(got[0].Sets) != 1 || got[0].Sets[0].RIR == nil || *got[0].Sets[0].RIR != n {
			t.Fatalf("rir=%d: %+v %v", n, got, err)
		}
	}
	w.Sets[0].RIR = nil
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	got, err := db.List(ctx, w.Date, w.Date)
	if err != nil || got[0].Sets[0].RIR != nil {
		t.Fatalf("could not clear rir: %+v %v", got, err)
	}
}

func TestTimedSets(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "timed.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	w := training.Workout{Date: "2026-12-26", Title: "Core", Sets: []training.Set{
		{Exercise: "Plank", Unit: "lb", DurationSeconds: ptr(45)},
		{Exercise: "Plank", Unit: "lb", DurationSeconds: ptr(0)},
		{Exercise: "Carry", Unit: "kg", DurationSeconds: ptr(90), Weight: ptr(20.0), Completed: ptr(false)},
	}}
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	got, err := db.List(ctx, w.Date, w.Date)
	if err != nil || len(got) != 1 || len(got[0].Sets) != 3 {
		t.Fatalf("load timed sets: %+v %v", got, err)
	}
	for i, set := range got[0].Sets {
		if set.Reps != nil || set.DurationSeconds == nil || *set.DurationSeconds != *w.Sets[i].DurationSeconds ||
			set.Completed == nil || *set.Completed != (i == 0) {
			t.Fatalf("timed set %d: %+v", i, set)
		}
	}
	for _, invalid := range []training.Set{
		{DurationSeconds: ptr(0), Completed: ptr(true)},
		{DurationSeconds: ptr(-1)},
		{DurationSeconds: ptr(86401)},
		{DurationSeconds: ptr(30), RIR: ptr(1)},
		{DurationSeconds: ptr(30), Reps: ptr(5)},
	} {
		invalid.Exercise, invalid.Unit = "Plank", "lb"
		w.Sets = []training.Set{invalid}
		if err := db.Save(ctx, &w); err == nil {
			t.Fatalf("accepted invalid timed set: %+v", invalid)
		}
	}
}
