package mobile

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/training"
)

func TestMobileRoundTrip(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "Kinisi trial.db")
	e, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	if _, err := os.Stat(path); err != nil {
		t.Fatal(err)
	}
	const workout = `{"date":"2026-12-23","title":"Upper","sets":[{"exercise":"Bench Press","weight":135,"reps":8,"unit":"lb","completed":true,"rir":0},{"exercise":"Bench Press","weight":135,"reps":8,"unit":"lb","completed":false}]}`
	const list = "/api/workouts?from=2026-12-21&to=2026-12-27"
	if _, err := e.Request("POST", "/api/workouts", workout); err != nil {
		t.Fatal(err)
	}
	if _, err := e.Request("GET", "/api/forecast?from=2026-12-24", ""); err != nil {
		t.Fatal(err)
	}
	preview, err := e.Request("GET", "/api/progression?from=2026-12-24&exercise=Bench%20Press", "")
	var next training.Recommendation
	if err != nil || json.Unmarshal([]byte(preview), &next) != nil || len(next.Sets) != 1 || next.Sets[0].RIR != nil || *next.Sets[0].Completed {
		t.Fatalf("invalid next-lift preview: %s %v", preview, err)
	}
	export := filepath.Join(dir, "Kinisi's copy.db")
	if err := e.Export(export); err != nil {
		t.Fatal(err)
	}
	if err := e.Export(export); !errors.Is(err, os.ErrExist) {
		t.Fatalf("overwrite allowed: %v", err)
	}
	if body, err := e.Request("DELETE", "/api/workouts/1", ""); err != nil || body != "" {
		t.Fatalf("delete: %q %v", body, err)
	}
	restored, err := Open(export)
	if err != nil {
		t.Fatal(err)
	}
	defer restored.Close()
	body, err := restored.Request("GET", list, "")
	if err != nil {
		t.Fatal(err)
	}
	var rows []training.Workout
	if err = json.Unmarshal([]byte(body), &rows); err != nil {
		t.Fatal(err)
	}
	if len(rows) != 1 || len(rows[0].Sets) != 2 || !*rows[0].Sets[0].Completed || *rows[0].Sets[1].Completed {
		t.Fatalf("incorrect export: %s", body)
	}
	if !strings.Contains(body, `"rir":0`) {
		t.Fatalf("lost zero reps in reserve in backup: %s", body)
	}
	if err := e.Close(); err != nil {
		t.Fatal(err)
	}
	if _, err := e.Request("GET", list, ""); !errors.Is(err, errClosed) {
		t.Fatal(err)
	}
	if err := e.Sync(""); !errors.Is(err, errClosed) {
		t.Fatal(err)
	}
	if err := e.Export(export); !errors.Is(err, errClosed) {
		t.Fatal(err)
	}
}

func TestMobileErrors(t *testing.T) {
	if _, err := Open(""); err == nil {
		t.Fatal("missing path allowed")
	}
	e, err := Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	if _, err := e.Request("GET", "https://example.com/", ""); err == nil {
		t.Fatal("accepted remote URL")
	}
	if _, err := e.Request("POST", "/api/workouts", "not JSON"); err == nil || !strings.Contains(err.Error(), "invalid workout") {
		t.Fatalf("expected validation error, got %v", err)
	}
	if err := e.Sync(""); err == nil {
		t.Fatal("missing Garmin key allowed")
	}
}

func TestRetiredProviderKeepsImportedHistory(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "history.db")
	old, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	run := garmin.Activity{ID: 2<<51 | 42, Name: "WHOOP · running", StartLocal: "2026-12-23 20:00:00"}
	run.Type.Key = "running"
	if err := old.db.ImportActivities(ctx, []garmin.Activity{run}); err != nil {
		t.Fatal(err)
	}
	if err := old.Close(); err != nil {
		t.Fatal(err)
	}

	app, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	if err := app.SyncProvider("WHOOP", "legacy"); err == nil || err.Error() != "invalid activity provider or token" {
		t.Fatalf("expected unsupported provider, got %v", err)
	}
	rows, err := app.db.Activities(ctx, "2026-12-22", "2026-12-24")
	if err != nil || len(rows) != 1 || rows[0].ID != run.ID || rows[0].Name != run.Name {
		t.Fatalf("lost imported history: %v %v", rows, err)
	}
}

func TestLocalRunExclusions(t *testing.T) {
	path := filepath.Join(t.TempDir(), "kinisi.db")
	e, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	a := garmin.Activity{ID: 55, Name: "Run", Type: garmin.ActivityType{Key: "running"}, StartLocal: "2026-12-26 09:00:00", StartGMT: "2026-12-26 00:00:00"}
	b := a
	b.ID = 56
	rows := []garmin.Activity{a, b}
	ctx := context.Background()
	if err = e.db.ImportActivities(ctx, rows); err != nil {
		t.Fatal(err)
	}
	e.Close()
	data, _ := json.Marshal(map[int64]string{55: a.StartGMT, 56: "2026-12-26 00:00:01"})
	if err = os.WriteFile(path+".excluded-runs.json", data, 0600); err != nil {
		t.Fatal(err)
	}
	e, err = Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	for range 2 {
		got, err := e.db.Activities(ctx, "2026-12-26", "2026-12-26")
		if err != nil || len(got) != 1 || got[0].ID != 56 {
			t.Fatal(got, err)
		}
		if err = e.db.ImportActivities(ctx, rows); err != nil {
			t.Fatal(err)
		}
	}
}
