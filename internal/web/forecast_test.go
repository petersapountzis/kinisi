package web

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"reflect"
	"testing"
	"time"

	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/store"
	"github.com/petersapountzis/kinisi/internal/training"
)

func TestForecastInputs(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	today := time.Date(2026, 12, 28, 0, 0, 0, 0, time.UTC)
	for _, offset := range []int{-85, -84, 0, 1, 7} {
		date := today.AddDate(0, 0, offset).Format(time.DateOnly)
		if err := db.Save(ctx, &training.Workout{Date: date, Title: "Upper"}); err != nil {
			t.Fatal(err)
		}
	}
	if err := db.SavePlan(ctx, &training.Plan{Date: "2026-12-30", Title: "Training", Kind: "strength", Status: "planned"}); err != nil {
		t.Fatal(err)
	}
	if err := db.ImportActivities(ctx, []garmin.Activity{
		{ID: 1, Type: garmin.ActivityType{Key: "strength_training"}, StartLocal: "2026-12-31 21:30:00"},
		{ID: 2, Type: garmin.ActivityType{Key: "running"}, StartLocal: "2027-01-01 10:00:00"},
		{ID: 3, Type: garmin.ActivityType{Key: "fitness_equipment"}, StartLocal: "2027-01-03 16:00:00"},
	}); err != nil {
		t.Fatal(err)
	}
	history, blocked, err := forecastInputs(ctx, db, today)
	if err != nil {
		t.Fatal(err)
	}
	if len(history) != 3 || history[2].Date != "2026-12-29" || history[0].Date != "2026-10-05" || history[1].Date != "2026-12-28" {
		t.Fatalf("unexpected history: %+v", history)
	}
	want := map[string]bool{"2026-12-28": true, "2026-12-29": true, "2026-12-30": true, "2026-12-31": true, "2027-01-03": true}
	if !reflect.DeepEqual(blocked, want) {
		t.Fatalf("blocked dates: %+v", blocked)
	}
}

func TestForecastAPI(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	h := Handler(db)
	request := func(date string, status int) *httptest.ResponseRecorder {
		t.Helper()
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/forecast?from="+date, nil))
		if w.Code != status {
			t.Fatalf("from=%q: got %d %s", date, w.Code, w.Body.String())
		}
		return w
	}
	request("", 400)
	request("2026-02-29", 400)
	response := request("2026-12-28", 200)
	var suggestions []training.Suggestion
	if err := json.Unmarshal(response.Body.Bytes(), &suggestions); err != nil || suggestions == nil {
		t.Fatalf("expected array: %s", response.Body.String())
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	request("2026-12-28", 500)
}

func TestForecastPreviewFromSavedLift(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	reps, weight := 8, 135.0
	set := training.Set{Exercise: "Barbell Bench Press", Unit: "lb", Reps: &reps, Weight: &weight}
	past := training.Workout{Date: "2026-12-21", Title: "Upper", Sets: []training.Set{set, set, set}}
	if err := db.Save(ctx, &past); err != nil {
		t.Fatal(err)
	}

	h := Handler(db)
	preview := func() []training.Suggestion {
		t.Helper()
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("GET", "/api/forecast?from=2026-12-28", nil))
		var suggestions []training.Suggestion
		if err := json.Unmarshal(w.Body.Bytes(), &suggestions); err != nil || len(suggestions) == 0 {
			t.Fatalf("preview: %s", w.Body.String())
		}
		return suggestions
	}
	first := preview()[0]
	if first.Date != "2026-12-28" || len(first.Exercises) != 1 || len(first.Exercises[0].Sets) != 3 {
		t.Fatalf("unexpected preview: %+v", first)
	}
	for _, row := range first.Exercises[0].Sets {
		if row.Completed == nil || *row.Completed || row.Weight == nil || *row.Weight != 145 {
			t.Fatalf("expected unlogged +10lb target: %+v", row)
		}
	}
	if rows, err := db.List(ctx, "2026-12-28", "2027-01-03"); err != nil || len(rows) != 0 {
		t.Fatalf("preview wrote workouts: %v %v", rows, err)
	}
	accepted := training.Workout{Date: first.Date, Title: first.Title, Sets: first.Exercises[0].Sets}
	if err := db.Save(ctx, &accepted); err != nil {
		t.Fatal(err)
	}
	for _, draft := range preview() {
		if draft.Date == accepted.Date {
			t.Fatalf("suggestion duplicated accepted date %s", draft.Date)
		}
	}
}
