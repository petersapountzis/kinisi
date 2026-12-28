package store

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/training"
)

func TestActivityImportPreservesNotes(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "kinisi.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	distance := 5000.0
	a := garmin.Activity{ID: 1, Name: "Morning run", Type: garmin.ActivityType{Key: "running"}, StartLocal: "2026-12-23 08:30:00", Distance: &distance}
	if err = db.ImportActivities(ctx, []garmin.Activity{a}); err != nil {
		t.Fatal(err)
	}
	if err = db.SetActivityNotes(ctx, 1, "Felt good"); err != nil {
		t.Fatal(err)
	}
	a.Name = "Easy run"
	if err = db.ImportActivities(ctx, []garmin.Activity{a}); err != nil {
		t.Fatal(err)
	}
	got, err := db.Activities(ctx, "2026-12-23", "2026-12-23")
	if err != nil || len(got) != 1 || got[0].Name != "Easy run" || got[0].Notes != "Felt good" || *got[0].Distance != 5000 {
		t.Fatalf("activities: %+v %v", got, err)
	}
}
func TestActivityBatchRollback(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "kinisi.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	err = db.ImportActivities(ctx, []garmin.Activity{{ID: 1, StartLocal: "2026-12-23"}, {ID: 2, StartLocal: "bad"}})
	if err == nil {
		t.Fatal("expected invalid date")
	}
	got, err := db.Activities(ctx, "2026-12-01", "2026-12-31")
	if err != nil || len(got) != 0 {
		t.Fatalf("partial import: %+v %v", got, err)
	}
}

func TestLinkGarminActivity(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "kinisi.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	a := garmin.Activity{ID: 9, StartLocal: "2026-12-23 08:00:00", Type: garmin.ActivityType{Key: "strength_training"}}
	if err = db.ImportActivities(ctx, []garmin.Activity{a}); err != nil {
		t.Fatal(err)
	}
	id := a.ID
	workout := training.Workout{Date: "2026-12-23", Title: "Strength", GarminActivityID: &id, Sets: []training.Set{{Exercise: "Squat", Reps: ptr(5), Weight: ptr(float64(100)), Unit: "lb"}}}
	if err = db.Save(ctx, &workout); err != nil {
		t.Fatal(err)
	}
	got, err := db.List(ctx, "2026-12-23", "2026-12-23")
	if err != nil || len(got) != 1 || got[0].GarminActivityID == nil || *got[0].GarminActivityID != 9 {
		t.Fatalf("link: %+v %v", got, err)
	}
	duplicate := workout
	duplicate.ID = 0
	if err = db.Save(ctx, &duplicate); err == nil {
		t.Fatal("expected duplicate link to fail")
	}
}

func TestSyncCheckpointIsAtomic(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "kinisi.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	now := time.Now().UTC()
	checkpoint := garmin.SyncCheckpoint{LastSuccess: now, LastFullSuccess: now}
	items := []garmin.Activity{{ID: 1, StartLocal: "2026-12-23"}, {ID: 2, StartLocal: "bad"}}
	if err = db.SaveGarminSync(ctx, items, checkpoint); err == nil {
		t.Fatal("expected invalid activity error")
	}
	got, err := db.GarminSyncState(ctx)
	if err != nil || !got.LastSuccess.IsZero() {
		t.Fatalf("checkpoint was saved on failure: %+v %v", got, err)
	}
	if err = db.SaveGarminSync(ctx, items[:1], checkpoint); err != nil {
		t.Fatal(err)
	}
	got, err = db.GarminSyncState(ctx)
	if err != nil || !got.LastSuccess.Equal(now) || !got.LastFullSuccess.Equal(now) {
		t.Fatalf("checkpoint missing: %+v %v", got, err)
	}
}

type syncTestClient struct {
	calls    [][2]string
	activity garmin.Activity
}

func (c *syncTestClient) Token(context.Context, string) (string, error) { return "token", nil }
func (c *syncTestClient) Activities(_ context.Context, _ string, _, _ int, from, to string) ([]garmin.Activity, error) {
	c.calls = append(c.calls, [2]string{from, to})
	return []garmin.Activity{c.activity}, nil
}
func TestSyncPersistsCheckpointAndNotesAcrossRestart(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "data.db")
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	client := &syncTestClient{activity: garmin.Activity{ID: 42, Name: "Morning run", Type: garmin.ActivityType{Key: "running"}, StartLocal: "2026-12-23 08:00:00"}}
	syncer := garmin.Syncer{Client: client, Store: db, Key: "test"}
	if _, err = syncer.Sync(ctx); err != nil {
		t.Fatal(err)
	}
	if client.calls[0] != [2]string{} {
		t.Fatal("first sync must be full")
	}
	if err = db.SetActivityNotes(ctx, 42, "Easy effort"); err != nil {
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
	client.activity.Name = "Updated run"
	syncer = garmin.Syncer{Client: client, Store: db, Key: "test"}
	if _, err = syncer.Sync(ctx); err != nil {
		t.Fatal(err)
	}
	if client.calls[1][0] == "" || client.calls[1][1] == "" {
		t.Fatal("sync after restart must be incremental")
	}
	got, err := db.Activities(ctx, "2026-12-23", "2026-12-23")
	if err != nil || len(got) != 1 || got[0].Name != "Updated run" || got[0].Notes != "Easy effort" {
		t.Fatalf("synced activities: %+v %v", got, err)
	}
}

func TestAutomaticStrengthLink(t *testing.T) {
	ctx := context.Background()
	for _, order := range []string{"workout-first", "garmin-first"} {
		t.Run(order, func(t *testing.T) {
			db, err := Open(filepath.Join(t.TempDir(), "auto.db"))
			if err != nil {
				t.Fatal(err)
			}
			defer db.Close()
			a := garmin.Activity{ID: 27, StartLocal: "2026-12-23 08:00:00", Type: garmin.ActivityType{Key: "strength_training"}}
			w := training.Workout{Date: "2026-12-23", Title: "Upper", Sets: []training.Set{{Exercise: "Bench", Reps: ptr(8), Weight: ptr(float64(100)), Unit: "lb"}}}
			if order == "workout-first" {
				if err = db.Save(ctx, &w); err != nil {
					t.Fatal(err)
				}
				if err = db.ImportActivities(ctx, []garmin.Activity{a}); err != nil {
					t.Fatal(err)
				}
			} else {
				if err = db.ImportActivities(ctx, []garmin.Activity{a}); err != nil {
					t.Fatal(err)
				}
				if err = db.Save(ctx, &w); err != nil {
					t.Fatal(err)
				}
			}
			got, err := db.List(ctx, w.Date, w.Date)
			if err != nil || len(got) != 1 || got[0].GarminActivityID == nil || *got[0].GarminActivityID != a.ID || len(got[0].Sets) != 1 {
				t.Fatalf("automatic match: %+v %v", got, err)
			}
		})
	}
}
func TestAutomaticStrengthLinkSkipsAmbiguousActivities(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "ambiguous.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	activities := []garmin.Activity{{ID: 1, StartLocal: "2026-12-23 08:00:00", Type: garmin.ActivityType{Key: "strength_training"}}, {ID: 2, StartLocal: "2026-12-23 09:00:00", Type: garmin.ActivityType{Key: "strength_training"}}}
	if err = db.ImportActivities(ctx, activities); err != nil {
		t.Fatal(err)
	}
	w := training.Workout{Date: "2026-12-23", Title: "Upper"}
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	got, err := db.List(ctx, w.Date, w.Date)
	if err != nil || len(got) != 1 || got[0].GarminActivityID != nil {
		t.Fatalf("ambiguous match: %+v %v", got, err)
	}
}

func TestAutomaticStrengthLinkReconsideredWhenAmbiguous(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "later.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	w := training.Workout{Date: "2026-12-23", Title: "Upper"}
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	first := garmin.Activity{ID: 1, StartLocal: "2026-12-23 08:00:00", Type: garmin.ActivityType{Key: "strength_training"}}
	if err = db.ImportActivities(ctx, []garmin.Activity{first}); err != nil {
		t.Fatal(err)
	}
	got, err := db.List(ctx, w.Date, w.Date)
	if err != nil || got[0].GarminActivityID == nil {
		t.Fatalf("initial link: %+v %v", got, err)
	}
	duration := 1800.0
	first.Duration = &duration
	duplicate := first
	duplicate.ID += 1 << 51
	for i := 0; i < 2; i++ {
		if err = db.ImportActivities(ctx, []garmin.Activity{first, duplicate}); err != nil {
			t.Fatal(err)
		}
		got, err = db.List(ctx, w.Date, w.Date)
		if err != nil || got[0].GarminActivityID == nil || *got[0].GarminActivityID != first.ID {
			t.Fatalf("overlap cleared existing link: %+v %v", got, err)
		}
	}
	second := garmin.Activity{ID: 2, StartLocal: "2026-12-23 09:00:00", Type: garmin.ActivityType{Key: "strength_training"}}
	if err = db.ImportActivities(ctx, []garmin.Activity{second}); err != nil {
		t.Fatal(err)
	}
	got, err = db.List(ctx, w.Date, w.Date)
	if err != nil || got[0].GarminActivityID != nil {
		t.Fatalf("ambiguous link remained: %+v %v", got, err)
	}
	// An explicit choice survives later syncs, even when the day remains ambiguous.
	id := int64(1)
	w.GarminActivityID = &id
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	if err = db.ImportActivities(ctx, []garmin.Activity{first, second}); err != nil {
		t.Fatal(err)
	}
	got, err = db.List(ctx, w.Date, w.Date)
	if err != nil || got[0].GarminActivityID == nil || *got[0].GarminActivityID != 1 {
		t.Fatalf("explicit link lost: %+v %v", got, err)
	}
}

func TestRunPlanReconciliation(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "kinisi.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	const day = "2026-12-23"
	save := func(kind, status string) {
		p := training.Plan{Date: day, Title: "Easy 5 mi", Kind: kind, Status: status}
		if err := db.SavePlan(ctx, &p); err != nil {
			t.Fatal(err)
		}
	}
	save("run", "planned")
	save("strength", "planned")
	save("run", "skipped")
	meters := 4.8 * 1609.344
	run := garmin.Activity{ID: 1, Type: garmin.ActivityType{Key: "trail_running"}, StartLocal: day + " 23:30:00", Distance: &meters}
	bike := run
	bike.ID, bike.Type.Key = 2, "cycling"
	sync := func(rows ...garmin.Activity) {
		if err := db.ImportActivities(ctx, rows); err != nil {
			t.Fatal(err)
		}
	}
	check := func(status string) {
		plans, err := db.Plans(ctx, day, day)
		if err != nil || len(plans) < 3 || plans[0].Status != status || plans[0].Title != "Easy 5 mi" || plans[1].Status != "planned" || plans[2].Status != "skipped" {
			t.Fatalf("want %s, got %+v %v", status, plans, err)
		}
		if status == "completed" && (plans[0].MatchedActivityID != 1 || plans[0].RunComparison != "5 mi planned · −0.20 mi") {
			t.Fatal(plans[0])
		}
		if status == "planned" && plans[0].MatchedActivityID != 0 {
			t.Fatal(plans[0])
		}
	}
	sync(bike)
	check("planned")
	for range 2 {
		sync(run)
		check("completed")
	}
	rows, err := db.Activities(ctx, day, day)
	if err != nil || len(rows) != 2 || *rows[0].Distance != meters {
		t.Fatalf("activities %+v %v", rows, err)
	}
	run.ID = 3
	sync(run)
	check("planned")
	run.StartLocal = "2026-12-24"
	sync(run)
	check("completed")
	save("run", "planned")
	check("planned")
}

func TestRunComparison(t *testing.T) {
	meters := 5 * 1609.344
	if runComparison("Easy", &meters) != "" || runComparison("5 miles", &meters) != "5 mi planned" || runComparison("4,5 mi", &meters) != "4.5 mi planned · +0.50 mi" || runComparison("5mi", nil) != "5 mi planned" {
		t.Fatal("unexpected run comparison")
	}
}

func TestRunCompletedBeforeSync(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "kinisi.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	const day = "2026-12-23"
	p := training.Plan{Date: day, Title: "Easy 5 mi", Kind: "run", Status: "completed"}
	if err := db.SavePlan(ctx, &p); err != nil {
		t.Fatal(err)
	}
	meters := 4.8 * 1609.344
	run := garmin.Activity{ID: 1, Type: garmin.ActivityType{Key: "running"}, StartLocal: day + " 09:00:00", Distance: &meters}
	importAndCheck := func(wantID int64, comparison string) {
		t.Helper()
		if err := db.ImportActivities(ctx, []garmin.Activity{run}); err != nil {
			t.Fatal(err)
		}
		plans, err := db.Plans(ctx, day, day)
		if err != nil || len(plans) != 1 || plans[0].Status != "completed" || plans[0].MatchedActivityID != wantID || plans[0].RunComparison != comparison {
			t.Fatalf("want completed plan with activity %d and comparison %q, got %+v %v", wantID, comparison, plans, err)
		}
	}
	importAndCheck(1, "5 mi planned · −0.20 mi")
	// A second recording removes the link but preserves manual completion.
	run.ID = 2
	importAndCheck(0, "")
}
