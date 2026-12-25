package training

import (
	"strings"
	"testing"
	"time"
)

func forecastLift(date, title, exercise string) Workout {
	reps, weight, done := 8, 100.0, true
	return Workout{Date: date, Title: title, Sets: []Set{{Exercise: exercise, Unit: "lb", Reps: &reps, Weight: &weight, Completed: &done}}}
}

func TestForecastFridayLowerAndNoProjectionAsProgress(t *testing.T) {
	friday := time.Date(2026, time.December, 25, 22, 0, 0, 0, time.FixedZone("Pacific", -8*3600))
	lower := forecastLift("2026-12-22", "Lower A", "Barbell Squat")
	lower.Sets = append(lower.Sets, lower.Sets[0])
	skipped := forecastLift("", "", "Deadlift").Sets[0]
	*skipped.Completed = false
	lower.Sets = append(lower.Sets, skipped)
	history := []Workout{
		forecastLift("2026-12-24", "Upper B", "Rows"),
		lower,
		forecastLift("2026-12-21", "Upper A", "Barbell Bench Press"),
	}
	got := Forecast(friday, history, nil)
	if len(got) != 4 || got[0].Date != "2026-12-25" || got[0].Title != "Lower body" || got[3].Date != "2026-12-31" {
		t.Fatalf("unexpected horizon: %+v", got)
	}
	for _, i := range []int{0, 2} {
		s := got[i]
		if s.Title != "Lower body" || len(s.Exercises) != 1 || s.Exercises[0].Exercise != "Barbell Squat" || len(s.Exercises[0].Sets) != 2 {
			t.Fatalf("wrong template: %+v", s)
		}
		for _, set := range s.Exercises[0].Sets {
			if set.Completed == nil || *set.Completed || set.Weight == nil || *set.Weight != 110 {
				t.Fatalf("expected unlogged single-step increase: %+v", set)
			}
		}
	}
	if *lower.Sets[0].Weight != 100 || !*lower.Sets[0].Completed {
		t.Fatal("source mutated")
	}
}

func TestForecastColdStartAndOccupiedDates(t *testing.T) {
	monday := time.Date(2026, 12, 21, 0, 0, 0, 0, time.UTC)
	history := []Workout{forecastLift("2026-12-17", "Lower Rehab", "Leg Press"), {Date: "2026-12-21", Title: "Draft"}}
	got := Forecast(monday, history, map[string]bool{"2026-12-24": true})
	if len(got) != 2 || got[0].Date != "2026-12-22" || got[1].Date != "2026-12-25" {
		t.Fatalf("occupied dates: %+v", got)
	}
	for _, day := range got {
		if !strings.Contains(day.Reason, "Starter") || len(day.Exercises) == 0 {
			t.Fatalf("starter missing: %+v", day)
		}
		for _, e := range day.Exercises {
			if e.ExerciseID == nil || len(e.Sets) == 0 {
				t.Fatalf("unlinked starter: %+v", e)
			}
			for _, s := range e.Sets {
				if s.Weight != nil || s.Completed == nil || *s.Completed {
					t.Fatalf("starter set: %+v", s)
				}
			}
		}
	}
}

func TestForecastRecurrentFullBody(t *testing.T) {
	history := []Workout{}
	for _, date := range []string{"2026-12-09", "2026-12-16"} {
		lift := forecastLift(date, "Strength", "Bench Press")
		lift.Sets = append(lift.Sets, forecastLift(date, "", "Leg Press").Sets[0])
		history = append(history, lift)
	}
	wednesday := time.Date(2026, 12, 23, 0, 0, 0, 0, time.UTC)
	got := Forecast(wednesday, history, nil)
	if len(got) != 4 || got[0].Date != "2026-12-23" || got[0].Title != "Full body" || len(got[0].Exercises) != 2 {
		t.Fatalf("did not learn full-body Wednesday: %+v", got)
	}
}

func TestForecastAcceptedDraftOnlyAffectsSchedule(t *testing.T) {
	today := time.Date(2026, 12, 26, 0, 0, 0, 0, time.UTC)
	for _, title := range []string{"Upper body", "Lower body"} {
		draft := forecastLift("2026-12-28", title, "Bench Press")
		*draft.Sets[0].Completed = false
		got := Forecast(today, []Workout{draft}, nil)
		if len(got) != 3 || got[0].Date != "2026-12-29" || got[0].Title == title {
			t.Fatalf("draft did not reserve split: %+v", got)
		}
		for _, day := range got {
			if !strings.Contains(day.Reason, "Starter") {
				t.Fatalf("learned exercises from draft: %+v", day)
			}
			for _, e := range day.Exercises {
				if e.Sets[0].Weight != nil {
					t.Fatal("draft weight was used")
				}
			}
		}
	}
}

func TestForecastLimitsCombinedSets(t *testing.T) {
	day := time.Date(2026, 12, 28, 0, 0, 0, 0, time.UTC)
	template := forecastLift("2026-12-21", "Upper", "Bench Press")
	template.Sets = append(template.Sets, forecastLift("", "", "Rows").Sets[0])
	history := []Workout{template}
	for _, exercise := range []string{"Bench Press", "Rows"} {
		w := forecastLift("2026-12-24", "Upper", exercise)
		for len(w.Sets) < 60 {
			w.Sets = append(w.Sets, w.Sets[0])
		}
		history = append(history, w)
	}
	got := Forecast(day, history, nil)
	if len(got) == 0 || len(got[0].Exercises) != 2 || len(got[0].Exercises[0].Sets)+len(got[0].Exercises[1].Sets) != 100 {
		t.Fatal("expected 100 sets across two exercises")
	}
}

func TestForecastPreservesEarlierDaysWhenThursdayAccepted(t *testing.T) {
	today := time.Date(2026, 12, 21, 0, 0, 0, 0, time.UTC)
	draft := forecastLift("2026-12-24", "Upper body", "Bench Press")
	*draft.Sets[0].Completed = false
	got := Forecast(today, []Workout{draft}, nil)
	if len(got) != 3 || got[0].Title != upperDay || got[1].Title != lowerDay || got[2].Title != lowerDay {
		t.Fatalf("wrong balance: %+v", got)
	}
}

func TestForecastRehabBlocksStaleProgression(t *testing.T) {
	history := []Workout{
		forecastLift("2026-12-15", "Lower", "Barbell Squat"),
		forecastLift("2026-12-18", "Lower Rehab", "Barbell Squat"),
	}
	got := Forecast(time.Date(2026, 12, 22, 0, 0, 0, 0, time.UTC), history, nil)
	rec := got[0].Exercises[0]
	if rec.Exercise != "Barbell Squat" || rec.Sets[0].Weight != nil || rec.Sets[0].Reps != nil || rec.Increment != 0 || !strings.Contains(rec.Reason, "rehab") {
		t.Fatalf("expected manual review after rehab: %+v", rec)
	}
}
