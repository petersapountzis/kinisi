package training

import (
	"strings"
	"testing"
)

func progressionSet(name string, reps int, weight float64, done bool) Set {
	return Set{Exercise: name, Reps: &reps, Weight: &weight, Unit: "lb", Completed: &done}
}

func TestRecommendEquipmentAndRepThreshold(t *testing.T) {
	for _, tc := range []struct {
		name     string
		min, max int
		step     float64
	}{
		{"Bench Press", 6, 8, 10},
		{"Barbell Squat", 6, 8, 10},
		{"DB Bench", 6, 8, 5},
		{"Bulgarian Split Squat with Dumbbells", 6, 8, 10},
		{"Dumbbell Lateral Raise", 10, 15, 5},
		{"Dumbbell Skull Crusher", 10, 15, 5},
		{"Leg Press", 8, 12, 5},
		{"Seated Cable Row", 8, 12, 5},
		{"Assisted Machine Chin-up", 8, 12, 0},
		{"Custom press", 6, 8, 0},
	} {
		t.Run(tc.name, func(t *testing.T) {
			s := progressionSet(tc.name, tc.max, 65, true)
			workout := Workout{Date: "2026-12-15", Sets: []Set{s, s, s}}
			rec := Recommend(tc.name, []Workout{workout})
			if rec.MinReps != tc.min || rec.MaxReps != tc.max || rec.Increment != tc.step || len(rec.Sets) != 3 || rec.Reason == "" {
				t.Fatalf("recommendation: %+v", rec)
			}
			for _, row := range rec.Sets {
				if row.Completed == nil || *row.Completed || *row.Weight != 65+tc.step || tc.step > 0 && *row.Reps != tc.min {
					t.Errorf("bad draft: %+v", row)
				}
			}
			*rec.Sets[0].Weight = 200
			if *s.Weight != 65 || *rec.Sets[1].Weight != 65+tc.step {
				t.Fatal("editing the draft mutated history or another set")
			}
		})
	}
}

func TestRecommendHoldsLoad(t *testing.T) {
	const name = "Bench Press"
	top := progressionSet(name, 8, 185, true)
	kg := top
	kg.Unit = "kg"
	for _, tc := range []struct {
		title string
		sets  []Set
		count int
	}{
		{"First short", []Set{progressionSet(name, 7, 185, true), top}, 2},
		{"Last short", []Set{top, progressionSet(name, 6, 185, true)}, 2},
		{"Incomplete", []Set{top, progressionSet(name, 8, 185, false)}, 1},
		{"No targets", []Set{top, {Exercise: name, Unit: "lb"}}, 1},
		{"Mixed", []Set{top, progressionSet(name, 8, 195, true)}, 2},
		{"Mixed units", []Set{top, kg}, 2},
		{"Metric", []Set{kg, kg}, 2},
		{"Bodyweight", []Set{progressionSet(name, 12, 0, true)}, 1},
	} {
		t.Run(tc.title, func(t *testing.T) {
			rec := Recommend(name, []Workout{{Title: tc.title, Sets: tc.sets}})
			if len(rec.Sets) != tc.count || rec.Reason == "" {
				t.Fatalf("recommendation: %+v", rec)
			}
			for i, s := range rec.Sets {
				if *s.Weight != *tc.sets[i].Weight || *s.Reps != *tc.sets[i].Reps || s.Unit != tc.sets[i].Unit || *s.Completed {
					t.Fatalf("set %d changed", i)
				}
			}
		})
	}
}

func TestRecommendOnlyLatestCompletedSession(t *testing.T) {
	const name = "Bench Press"
	s := progressionSet(name, 8, 185, true)
	id := "73"
	s.ExerciseID = &id
	history := []Workout{
		{Date: "2026-12-19", Sets: []Set{progressionSet(name, 8, 250, false)}},
		{Date: "2026-12-16", Sets: []Set{s, progressionSet("Rows", 8, 60, false), s}},
		{Date: "2026-12-12", Sets: []Set{progressionSet(name, 6, 135, true)}},
	}
	rec := Recommend(" bench press ", history)
	if len(rec.Sets) != 2 || *rec.Sets[0].Weight != 195 || *rec.Sets[0].ExerciseID != id || !strings.Contains(rec.Reason, "185 lb") {
		t.Fatalf("wrong load: %+v", rec)
	}
}

func TestRecommendColdStart(t *testing.T) {
	for _, name := range []string{"Bench Press", "Seated Cable Row", "Dumbbell Shoulder Press", "Leg Press", "Leg Curl", "Hip Thrust"} {
		rec := Recommend(name, nil)
		if rec.ExerciseID == nil || len(rec.Sets) != 3 {
			t.Fatalf("missing defaults: %+v", rec)
		}
		w := Workout{Date: "2026-12-24", Title: "Suggested", Sets: rec.Sets}
		if err := w.Validate(); err != nil {
			t.Fatal(err)
		}
		for _, row := range w.Sets {
			if row.Weight != nil || *row.Completed || *row.Reps != rec.MinReps {
				t.Errorf("bad starting set %+v", row)
			}
		}
	}
}
