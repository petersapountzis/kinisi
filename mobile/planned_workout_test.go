package mobile

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"testing"

	"github.com/petersapountzis/kinisi/internal/training"
)

func TestStartMixedStrengthPlan(t *testing.T) {
	path := filepath.Join(t.TempDir(), "training.db")
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	request := func(method, route, body string, out any) {
		t.Helper()
		result, err := db.Request(method, "/api/"+route, body)
		if err != nil {
			t.Fatal(err)
		}
		if err := json.Unmarshal([]byte(result), out); err != nil {
			t.Fatal(err)
		}
	}
	encode := func(value any) string {
		t.Helper()
		data, err := json.Marshal(value)
		if err != nil {
			t.Fatal(err)
		}
		return string(data)
	}
	const days = "?from=2026-12-26&to=2026-12-27"
	var plan training.Plan
	request("POST", "plans", `{"date":"2026-12-27","title":"Core","kind":"strength","status":"planned","notes":"Two rounds","sets":[
        {"exercise":"Crunch","reps":8,"weight":0,"unit":"lb"},
        {"exercise":"Plank","duration_seconds":45,"unit":"lb"}]}`, &plan)
	var plans []training.Plan
	request("GET", "plans"+days, "", &plans)
	if len(plans) != 1 || len(plans[0].Sets) != 2 {
		t.Fatalf("missing targets: %+v", plans)
	}
	for _, set := range plans[0].Sets {
		if set.Completed == nil || *set.Completed {
			t.Fatalf("target already done: %+v", set)
		}
	}
	start := encode(training.Workout{Date: "2026-12-26", SourcePlanID: &plan.ID, Title: plan.Title, Notes: plan.Notes, Sets: plans[0].Sets})
	var workout training.Workout
	request("POST", "workouts", start, &workout)
	if _, err := db.Request("POST", "/api/workouts", start); err == nil {
		t.Fatal("started plan twice")
	}
	if len(workout.Sets) != 2 || workout.SourcePlanID != nil {
		t.Fatalf("bad start: %+v", workout)
	}
	// Move the pending hold before the logged crunch, then resume and finish.
	pending := workout.Sets[0]
	pending.Completed = new(bool)
	rir := 2
	workout.Sets[0].RIR = &rir
	*workout.Sets[0].Completed = true
	// Insert a pending round immediately before the logged round of the same exercise.
	workout.Sets[0].StartsCard = true
	workout.Sets = []training.Set{workout.Sets[1], pending, workout.Sets[0]}
	request("PUT", fmt.Sprintf("workouts/%d", workout.ID), encode(workout), &workout)
	var active []training.Workout
	request("GET", "workouts"+days, "", &active)
	if len(active) != 1 || len(active[0].Sets) != 3 {
		t.Fatalf("missing active workout: %+v", active)
	}
	workout = active[0]
	hold, rep := workout.Sets[0], workout.Sets[2]
	if workout.Sets[1].Exercise != "Crunch" || *workout.Sets[1].Completed || workout.Sets[1].StartsCard || !rep.StartsCard {
		t.Fatalf("lost separate crunch cards: %+v", workout.Sets)
	}
	if hold.Exercise != "Plank" || *hold.Completed || rep.Exercise != "Crunch" || !*rep.Completed || rep.RIR == nil || *rep.RIR != rir {
		t.Fatalf("lost order or progress: %+v", workout)
	}
	*workout.Sets[0].Completed = true
	*workout.Sets[1].Completed = true
	request("PUT", fmt.Sprintf("workouts/%d", workout.ID), encode(workout), &workout)
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	db, err = Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	request("GET", "plans"+days, "", &plans)
	var saved []training.Workout
	request("GET", "workouts"+days, "", &saved)
	if len(plans) != 0 || len(saved) != 1 || saved[0].Notes != "Two rounds" || len(saved[0].Sets) != 3 {
		t.Fatalf("plans %+v workouts %+v", plans, saved)
	}
	hold, rep = saved[0].Sets[0], saved[0].Sets[2]
	if !*saved[0].Sets[1].Completed || saved[0].Sets[1].StartsCard || !rep.StartsCard {
		t.Fatalf("lost finished card boundary: %+v", saved[0].Sets)
	}
	if rep.RIR == nil || *rep.RIR != 2 || hold.Reps != nil || hold.DurationSeconds == nil || *hold.DurationSeconds != 45 || !*hold.Completed {
		t.Fatalf("lost logged data: %+v", saved)
	}
}
