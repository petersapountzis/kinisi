package mobile

import (
	"database/sql"
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"

	"github.com/petersapountzis/kinisi/internal/training"
)

func TestRoutineLifecycle(t *testing.T) {
	path := filepath.Join(t.TempDir(), "training.db")
	open := func(path string) *Engine {
		e, err := Open(path)
		if err != nil {
			t.Fatal(err)
		}
		return e
	}
	db := open(path)
	defer func() { db.Close() }()
	request := func(method, route, body string) string {
		t.Helper()
		result, err := db.Request(method, "/api/"+route, body)
		if err != nil {
			t.Fatal(err)
		}
		return result
	}
	const days = "?from=2026-12-01&to=2026-12-31"
	request("POST", "plans", `{"date":"2026-12-01","title":"Existing","kind":"strength","status":"planned"}`)
	before := request("GET", "plans"+days, "")
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	old, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = old.Exec("ALTER TABLE sets DROP COLUMN starts_card; DROP TABLE routines; PRAGMA user_version=13"); err != nil {
		t.Fatal(err)
	}
	old.Close()
	db = open(path)
	if request("GET", "plans"+days, "") != before || strings.TrimSpace(request("GET", "routines", "")) != "[]" {
		t.Fatal("upgrade changed plans or seeded routines")
	}
	const body = `{"title":" Upper A ","notes":"Slow","sets":[{"exercise":"Press","unit":"kg","reps":8,"weight":20,"completed":true,"rir":2},{"exercise":"Hold","unit":"lb","duration_seconds":45,"completed":true}]}`
	for _, bad := range []string{`{"title":"Empty"}`, strings.Replace(body, "Upper A", "", 1), strings.Replace(body, "kg", "oz", 1)} {
		if _, err := db.Request("POST", "/api/routines", bad); err == nil {
			t.Fatal("accepted", bad)
		}
	}
	var r training.Routine
	if err := json.Unmarshal([]byte(request("POST", "routines", body)), &r); err != nil {
		t.Fatal(err)
	}
	if r.ID != 1 || r.Title != "Upper A" || r.Notes != "Slow" || len(r.Sets) != 2 || r.Sets[0].Exercise != "Press" || *r.Sets[0].Reps != 8 || *r.Sets[0].Weight != 20 || r.Sets[0].Unit != "kg" || *r.Sets[1].DurationSeconds != 45 || r.Sets[1].Weight != nil {
		t.Fatalf("%+v", r)
	}
	for _, s := range r.Sets {
		if s.Completed == nil || *s.Completed || s.RIR != nil {
			t.Fatal("copied effort")
		}
	}
	encode := func(v any) string {
		b, err := json.Marshal(v)
		if err != nil {
			t.Fatal(err)
		}
		return string(b)
	}
	request("POST", "routines", encode(r))
	list := request("GET", "routines", "")
	if !strings.Contains(list, `"id":2`) {
		t.Fatal(list)
	}
	backup := filepath.Join(t.TempDir(), "backup.db")
	if err := db.Export(backup); err != nil {
		t.Fatal(err)
	}
	db.Close()
	for _, file := range []string{path, backup} {
		db = open(file)
		if request("GET", "routines", "") != list {
			t.Fatal("lost routines", file)
		}
		db.Close()
	}
	db = open(backup)
	request("POST", "workouts", encode(training.Workout{Title: r.Title, Date: "2026-12-02", Sets: r.Sets}))
	for _, date := range []string{"2026-12-09", "2026-12-16"} {
		request("POST", "plans", encode(training.Plan{Title: r.Title, Date: date, Kind: "strength", Status: "planned", Sets: r.Sets}))
	}
	plans := request("GET", "plans"+days, "")
	history := request("GET", "workouts"+days, "")
	request("PUT", "routines/1", `{"title":"Lower","sets":[{"exercise":"Squat","unit":"lb"}]}`)
	if !strings.Contains(request("GET", "routines", ""), "Squat") {
		t.Fatal("edit lost")
	}
	request("DELETE", "routines/1", "")
	if strings.TrimSpace(request("GET", "routines", "")) != "["+strings.Replace(encode(r), `"id":1`, `"id":2`, 1)+"]" || request("GET", "plans"+days, "") != plans || request("GET", "workouts"+days, "") != history {
		t.Fatal("copies changed")
	}
	if _, err := db.Request("PUT", "/api/routines/1", body); err == nil {
		t.Fatal("revived deleted routine")
	}
}
