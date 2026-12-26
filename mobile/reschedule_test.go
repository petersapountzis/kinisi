package mobile

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"reflect"
	"testing"

	"github.com/petersapountzis/kinisi/internal/training"
)

func TestReschedulePlanAcrossRestart(t *testing.T) {
	path := filepath.Join(t.TempDir(), "plans.db")
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	request := func(method, route, body string) string {
		t.Helper()
		response, err := db.Request(method, "/api/plans"+route, body)
		if err != nil {
			t.Fatal(err)
		}
		return response
	}
	created := request("POST", "", `{"date":"2026-12-25","title":"Easy","kind":"run","status":"planned","notes":"4 miles"}`)
	var plan training.Plan
	if err := json.Unmarshal([]byte(created), &plan); err != nil {
		t.Fatal(err)
	}
	plan.Date = "2026-12-27"
	payload, err := json.Marshal(plan)
	if err != nil {
		t.Fatal(err)
	}
	request("PUT", fmt.Sprintf("/%d", plan.ID), string(payload))
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	db, err = Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	result := request("GET", "?from=2026-12-25&to=2026-12-27", "")
	var plans []training.Plan
	if err := json.Unmarshal([]byte(result), &plans); err != nil {
		t.Fatal(err)
	}
	if len(plans) != 1 || !reflect.DeepEqual(plans[0], plan) {
		t.Fatalf("unexpected plans after move: %s", result)
	}
}
