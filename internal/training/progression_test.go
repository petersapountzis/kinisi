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

func TestRecommendRespectsReducedWeight(t *testing.T) {
	lift := func(date string, lb float64, done bool) Workout {
		return Workout{Date: date, Sets: []Set{progressionSet("DB Bench", 8, lb, done)}}
	}
	history := []Workout{lift("2026-12-19", 65, true), lift("2026-12-22", 80, false), lift("2026-12-05", 55, true), lift("2026-12-12", 70, true)}
	rec := Recommend("DB Bench", history)
	if *rec.Sets[0].Weight != 65 || !strings.Contains(rec.Reason, "moved down") {
		t.Fatalf("expected repeat after reduction: %+v", rec)
	}
	history = append(history, lift("2026-12-26", 65, true))
	rec = Recommend("DB Bench", history)
	if *rec.Sets[0].Weight != 70 || !strings.Contains(rec.Reason, "per hand") {
		t.Fatalf("expected progression: %+v", rec)
	}
}

func TestRecommendBSSUsesCombinedWeight(t *testing.T) {
	rec := Recommend("BSS", []Workout{{Sets: []Set{progressionSet("BSS", 8, 120, true)}}})
	if *rec.Sets[0].Weight != 130 || !strings.Contains(rec.Reason, "total") {
		t.Fatalf("unexpected BSS: %+v", rec)
	}
}

func TestEffortGuidesTargetsWithoutCopyingRIR(t *testing.T) {
	const name = "Bench Press"
	zero, two, five := 0, 2, 5
	for _, tc := range []struct {
		title                 string
		first, second         *int
		reps                  int
		wantWeight            float64
		wantFirst, wantSecond int
	}{
		{"failure", &zero, &two, 8, 185, 8, 8},
		{"spare", &two, &five, 7, 185, 8, 7},
		{"unknown", nil, &five, 7, 185, 7, 7},
		{"increase", &two, &two, 8, 195, 6, 6},
	} {
		t.Run(tc.title, func(t *testing.T) {
			a, b := progressionSet(name, tc.reps, 185, true), progressionSet(name, tc.reps, 185, true)
			a.RIR, b.RIR = tc.first, tc.second
			got := Recommend(name, []Workout{{Sets: []Set{a, b}}})
			if len(got.Sets) != 2 || *got.Sets[0].Reps != tc.wantFirst || *got.Sets[1].Reps != tc.wantSecond {
				t.Fatalf("bad rep targets: %+v", got)
			}
			for _, s := range got.Sets {
				if *s.Weight != tc.wantWeight || *s.Completed || s.RIR != nil {
					t.Fatalf("bad draft: %+v", got)
				}
			}
		})
	}
}

func TestProgressionUsesComparableSessions(t *testing.T) {
	const name = "Barbell Squat"
	lift := func(date string, lb float64, reps ...int) Workout {
		w := Workout{Date: date}
		for _, n := range reps {
			w.Sets = append(w.Sets, progressionSet(name, n, lb, true))
		}
		return w
	}
	latest := lift("2026-12-21", 185, 7, 6)
	steady := []Workout{latest, lift("2026-12-07", 185, 7, 6), lift("2026-12-14", 185, 7, 6)}
	rec := Recommend(name, steady)
	if !strings.Contains(rec.Reason, "Plateau") || *rec.Sets[0].Reps != 7 || *rec.Sets[1].Reps != 7 || *rec.Sets[1].Weight != 185 {
		t.Fatalf("expected a single rep: %+v", rec)
	}
	declining := []Workout{latest, lift("2026-12-07", 185, 8, 8), lift("2026-12-14", 185, 7, 7)}
	rec = Recommend(name, declining)
	if !strings.Contains(rec.Reason, "16 → 14 → 13") || *rec.Sets[0].Weight != 175 || *rec.Sets[1].Weight != 175 {
		t.Fatalf("expected barbell deload: %+v", rec)
	}
	rehab := lift("2026-12-14", 185, 7, 7)
	rehab.Title = "Rehab"
	partial := lift("2026-12-14", 185, 7, 7, 7)
	*partial.Sets[2].Completed = false
	for _, mid := range []Workout{rehab, partial, lift("2026-12-14", 185, 5, 5, 5), lift("2026-12-14", 175, 7, 7), lift("2026-12-21", 185, 7, 7)} {
		declining[2] = mid
		rec = Recommend(name, declining)
		if *rec.Sets[0].Weight != 185 || strings.Contains(rec.Reason, "fell") {
			t.Fatalf("misleading trend from %+v: %+v", mid, rec)
		}
	}
	paced := append(steady,
		lift("2026-11-01", 165, 7), lift("2026-11-03", 165, 7), lift("2026-11-05", 165, 7), lift("2026-11-07", 165, 8),
		lift("2026-11-11", 175, 7), lift("2026-11-13", 175, 7), lift("2026-11-15", 175, 7), lift("2026-11-17", 175, 8))
	rec = Recommend(name, paced)
	if !strings.Contains(rec.Reason, "every 4 sessions") || strings.Contains(rec.Reason, "Plateau") || *rec.Sets[1].Reps != 6 {
		t.Fatalf("did not learn own pace: %+v", rec)
	}
}
