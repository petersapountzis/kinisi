package training

import (
	"fmt"
	"slices"
	"strings"

	"github.com/petersapountzis/kinisi/internal/catalog"
)

// Recommendation is a draft. None of its sets represent work already performed.
type Recommendation struct {
	Exercise   string  `json:"exercise"`
	ExerciseID *string `json:"exercise_id,omitempty"`
	Sets       []Set   `json:"sets"`
	Reason     string  `json:"reason"`
	MinReps    int     `json:"min_reps"`
	MaxReps    int     `json:"max_reps"`
	Increment  float64 `json:"increment"`
}

// Recommend compares sets from one session only. History can arrive in either
// order. A saved plan without any completed reps never supplies a working load.
func Recommend(exercise string, history []Workout) Recommendation {
	name := strings.TrimSpace(exercise)
	var latest Workout
	var rows []Set
	var unfinished bool
	for _, w := range history {
		if w.Date < latest.Date || w.Date == latest.Date && w.ID < latest.ID {
			continue
		}
		var done []Set
		pending := false
		for _, s := range w.Sets {
			if !strings.EqualFold(strings.TrimSpace(s.Exercise), name) {
				continue
			}
			if (s.Completed != nil && !*s.Completed) || s.Weight == nil || s.Reps == nil {
				pending = true
				continue
			}
			done = append(done, s)
		}
		if len(done) > 0 {
			latest, rows, unfinished = w, done, pending
		}
	}

	r := Recommendation{Exercise: name}
	if len(rows) > 0 && rows[0].ExerciseID != nil {
		id := *rows[0].ExerciseID
		r.ExerciseID = &id
	}
	manual := isTherapy(latest.Title) || isTherapy(name)
	r.configure(len(rows) == 0 || manual)
	if len(rows) == 0 {
		r.Reason = "No completed sets yet. Choose a starting weight."
		for range 3 {
			reps, done := r.MinReps, false
			r.Sets = append(r.Sets, Set{Exercise: name, ExerciseID: r.ExerciseID, Unit: "lb", Reps: &reps, Completed: &done})
		}
		return r
	}

	first := rows[0]
	mixed, atTop := false, true
	for _, s := range rows {
		mixed = mixed || s.Unit != first.Unit || *s.Weight != *first.Weight
		atTop = atTop && *s.Reps >= r.MaxReps
	}
	if first.Unit != "lb" || mixed || *first.Weight == 0 {
		r.Increment = 0
	}
	increase := false
	switch {
	case manual:
		r.MinReps, r.MaxReps = 0, 0
		r.Increment = 0
		r.Reason = "Last logged during rehab. Choose a load manually."
	case unfinished:
		r.Reason = "Some sets were unfinished. Repeat the completed sets."
	case mixed:
		r.Reason = "Loads varied. Repeat each completed set before changing weights."
	case *first.Weight == 0:
		r.Reason = "Bodyweight session. Repeat the completed reps."
	case r.Increment == 0:
		r.Reason = "Equipment increment unknown. Repeat the last load."
	case !atTop:
		r.Reason = fmt.Sprintf("Keep %g lb until every set reaches %d reps.", *first.Weight, r.MaxReps)
	case *first.Weight+r.Increment > 10000:
		r.Reason = "Keep the last load. The next increment exceeds the input limit."
	default:
		increase = true
		r.Reason = fmt.Sprintf("Every set reached %d reps at %g lb. Try +%g lb.", r.MaxReps, *first.Weight, r.Increment)
	}

	for _, s := range rows {
		weight, reps, done := *s.Weight, *s.Reps, false
		if increase {
			weight += r.Increment
			reps = r.MinReps
		}
		target := Set{Exercise: name, ExerciseID: r.ExerciseID, Unit: s.Unit, Weight: &weight, Reps: &reps, Completed: &done}
		if manual {
			target.Weight = nil
			target.Reps = nil
		}
		r.Sets = append(r.Sets, target)
	}
	return r
}

// Catalog equipment wins over guesses from exercise names. Custom exercises
// stay custom even when their names match a standard lift.
func (r *Recommendation) configure(cold bool) {
	var equipment []string
	if lib, err := catalog.Load(); err == nil {
		if r.ExerciseID != nil {
			item, _ := lib.Lookup(*r.ExerciseID)
			equipment = item.Equipment
		} else {
			for i := range lib.Exercises {
				item := &lib.Exercises[i]
				if strings.EqualFold(item.Name, r.Exercise) {
					equipment = item.Equipment
					if cold {
						id := item.ID
						r.ExerciseID = &id
					}
					break
				}
			}
		}
	}
	name := strings.ToLower(r.Exercise)
	has := func(words ...string) bool {
		for _, word := range words {
			if strings.Contains(name, word) {
				return true
			}
		}
		return false
	}
	uses := func(kind string) bool { return slices.Contains(equipment, kind) }
	r.MinReps, r.MaxReps = 6, 8
	switch {
	case name == "bulgarian split squat with dumbbells" || name == "bulgarian split squat" || name == "bss":
		// Both dumbbells are logged together, in 5 lb steps per hand.
		r.Increment = 10
	case uses("machine") || uses("cable") || has("machine", "cable"):
		r.MinReps, r.MaxReps = 8, 12
		r.Increment = 5
	case uses("dumbbell") || has("dumbbell", "db "):
		r.Increment = 5
	case uses("barbell") || uses("trap_bar") || has("barbell", "bb ") || name == "squat" || name == "back squat" || name == "deadlift" || name == "bench":
		r.Increment = 10
	}
	if has("curl", "raise", "fly", "flyes", "extension", "skull crusher", "skullcrusher", "pushdown", "face pull") {
		r.MinReps, r.MaxReps = 10, 15
	}
	if has("assisted", "assistance", "isometric", "rehab") {
		r.Increment = 0
	}
}
