package web

import (
	"context"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/store"
)

func TestWorkoutAPI(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	handler := Handler(db)
	payload := `{"date":"2026-12-23","title":"Upper","sets":[{"exercise":"Bench","reps":5,"weight":135,"unit":"lb"}]}`
	req := httptest.NewRequest(http.MethodPost, "/api/workouts", strings.NewReader(payload))
	res := httptest.NewRecorder()
	handler.ServeHTTP(res, req)
	if res.Code != http.StatusCreated {
		t.Fatalf("create: %d %s", res.Code, res.Body.String())
	}
	req = httptest.NewRequest(http.MethodGet, "/api/workouts?from=2026-12-21&to=2026-12-27", nil)
	res = httptest.NewRecorder()
	handler.ServeHTTP(res, req)
	if res.Code != 200 || !strings.Contains(res.Body.String(), "Bench") {
		t.Fatalf("list: %d %s", res.Code, res.Body.String())
	}
	req = httptest.NewRequest(http.MethodPost, "/api/workouts", strings.NewReader(`{"date":"bad","title":"x","sets":[]}`))
	res = httptest.NewRecorder()
	handler.ServeHTTP(res, req)
	if res.Code != 400 {
		t.Fatalf("invalid payload: %d", res.Code)
	}
}

func TestActivitiesAndNotes(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	err = db.ImportActivities(context.Background(), []garmin.Activity{{ID: 42, Name: "Run", Type: garmin.ActivityType{Key: "running"}, StartLocal: "2026-12-23 07:00:00"}})
	if err != nil {
		t.Fatal(err)
	}
	handler := Handler(db)
	req := httptest.NewRequest(http.MethodPut, "http://kinisi.local/api/activities/42/notes", strings.NewReader(`{"notes":"Felt strong"}`))
	req.Header.Set("Origin", "http://kinisi.local")
	res := httptest.NewRecorder()
	handler.ServeHTTP(res, req)
	if res.Code != http.StatusNoContent {
		t.Fatalf("notes: %d %s", res.Code, res.Body.String())
	}
	req = httptest.NewRequest(http.MethodGet, "/api/activities?from=2026-12-23&to=2026-12-23", nil)
	res = httptest.NewRecorder()
	handler.ServeHTTP(res, req)
	if res.Code != 200 || !strings.Contains(res.Body.String(), "Felt strong") {
		t.Fatalf("activities: %d %s", res.Code, res.Body.String())
	}
	req = httptest.NewRequest(http.MethodPut, "http://kinisi.local/api/activities/42/notes", strings.NewReader(`{"notes":"Cross-site"}`))
	req.Header.Set("Origin", "https://other.example")
	res = httptest.NewRecorder()
	handler.ServeHTTP(res, req)
	if res.Code != http.StatusForbidden {
		t.Fatalf("cross-origin mutation: %d", res.Code)
	}
}

type statusSyncer struct{ status garmin.SyncStatus }

func (s statusSyncer) Sync(context.Context) (int, error) { return 0, nil }
func (s statusSyncer) Status() garmin.SyncStatus         { return s.status }
func TestGarminStatus(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	h := Handler(db, statusSyncer{status: garmin.SyncStatus{LastOutcome: "failed"}})
	req := httptest.NewRequest(http.MethodGet, "/api/garmin/status", nil)
	res := httptest.NewRecorder()
	h.ServeHTTP(res, req)
	if res.Code != 200 || !strings.Contains(res.Body.String(), `"last_outcome":"failed"`) {
		t.Fatalf("status: %d %s", res.Code, res.Body.String())
	}
}

func TestExerciseCatalogAPI(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	req := httptest.NewRequest(http.MethodGet, "/api/exercises", nil)
	w := httptest.NewRecorder()
	Handler(db).ServeHTTP(w, req)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"name":"Floor Dips"`) || !strings.Contains(w.Body.String(), `"muscles"`) {
		t.Fatalf("catalog: %d", w.Code)
	}
}
