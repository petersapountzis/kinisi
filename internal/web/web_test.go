package web

import (
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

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
