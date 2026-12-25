package training

import (
	"cmp"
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

type performance struct {
	date             string
	id               int64
	sets             []Set
	pending, therapy bool
}

func performances(name string, history []Workout) []performance {
	var log []performance
	for _, w := range history {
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
		if len(done) == 0 {
			continue
		}
		log = append(log, performance{w.Date, w.ID, done, pending, isTherapy(w.Title)})
	}
	slices.SortStableFunc(log, func(a, b performance) int {
		return cmp.Or(strings.Compare(b.date, a.date), cmp.Compare(b.id, a.id))
	})
	return log
}

// Count only consecutive comparable sessions. Keep separate trials, rehab,
// partial sets and load changes out of the rep trend. Typical time spent
// at each load comes from actual increases, never projected weights.
func trends(log []performance) (totals []int, pace int) {
	first := log[0].sets[0]
	var durations []int
	load := *first.Weight
	run := 0
	current := true
sessions:
	for i, p := range log {
		if p.pending || p.therapy || i > 0 && p.date == log[i-1].date {
			break
		}
		weight := *p.sets[0].Weight
		if weight <= 0 || weight > load {
			break
		}
		reps := 0
		for _, set := range p.sets {
			if set.Unit != first.Unit || *set.Weight != weight {
				break sessions
			}
			reps += *set.Reps
		}
		if weight < load {
			if !current {
				durations = append(durations, run)
			}
			current = false
			load, run = weight, 0
		}
		run++
		if current && len(p.sets) == len(log[0].sets) && len(totals) == i {
			totals = append(totals, reps)
		}
	}
	if !current {
		durations = append(durations, run)
	}
	if len(durations) >= 2 {
		slices.Sort(durations)
		pace = durations[len(durations)/2]
	}
	return
}

// Recommend returns a draft. RIR describes actual effort, so targets
// never copy it, even when repeating the exact same weights and reps.
func Recommend(exercise string, history []Workout) Recommendation {
	name := strings.TrimSpace(exercise)
	log := performances(name, history)
	var latest, previous performance
	if len(log) > 0 {
		latest = log[0]
	}
	if len(log) > 1 {
		previous = log[1]
	}
	rows := latest.sets
	r := Recommendation{Exercise: name}
	if len(rows) > 0 && rows[0].ExerciseID != nil {
		id := *rows[0].ExerciseID
		r.ExerciseID = &id
	}
	manual := latest.therapy || isTherapy(name)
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
	failure, spare := false, true
	shortest := 0
	for i, s := range rows {
		if *s.Reps < *rows[shortest].Reps {
			shortest = i
		}
		failure = failure || s.RIR != nil && *s.RIR == 0
		spare = spare && s.RIR != nil && *s.RIR >= 2
		mixed = mixed || s.Unit != first.Unit || *s.Weight != *first.Weight
		atTop = atTop && *s.Reps >= r.MaxReps
	}
	if first.Unit != "lb" || mixed || *first.Weight == 0 {
		r.Increment = 0
	}
	// Treat a lower logged working load as an override, irrespective of
	// whether it was entered on a suggestion or in a new workout.
	reduced := !previous.therapy && len(previous.sets) > 0
	for _, row := range previous.sets {
		reduced = reduced && row.Unit == first.Unit && *row.Weight > *first.Weight
	}
	totals, pace := trends(log)
	declining := len(totals) >= 3 && totals[0] < totals[1] && totals[1] < totals[2]
	plateau := len(totals) >= max(3, pace) && totals[0] == totals[1] && totals[1] == totals[2]
	increase, deload, addRep := false, false, false
	switch {
	case manual:
		r.MinReps, r.MaxReps = 0, 0
		r.Increment = 0
		r.Reason = "Last logged during rehab. Choose a load manually."
	case latest.pending:
		r.Reason = "Some sets were unfinished. Repeat the completed sets."
	case mixed:
		r.Reason = "Loads varied. Repeat each completed set before changing weights."
	case *first.Weight == 0:
		r.Reason = "Bodyweight session. Repeat the completed reps."
	case r.Increment == 0:
		r.Reason = "Equipment increment unknown. Repeat the last load."
	case declining:
		r.Reason = fmt.Sprintf("Reps fell %d → %d → %d at %g lb.", totals[2], totals[1], totals[0], *first.Weight)
		if *first.Weight > r.Increment {
			deload = true
			r.Reason += fmt.Sprintf(" Try a lighter session at %g lb.", *first.Weight-r.Increment)
		} else {
			r.Reason += " Review the load before repeating."
		}
	case failure:
		r.Reason = "A set reached 0 RIR. Repeat this load with a rep in reserve."
	case reduced:
		r.Reason = fmt.Sprintf("You moved down to %g lb. Repeat it once before increasing.", *first.Weight)
	case !atTop && plateau:
		addRep = true
		r.Reason = fmt.Sprintf("Plateau at %d total reps for three sessions. Try one more rep on set %d.", totals[0], shortest+1)
	case !atTop && spare:
		addRep = true
		r.Reason = fmt.Sprintf("At least 2 reps in reserve on every set. Try one more rep on set %d.", shortest+1)
	case !atTop:
		r.Reason = fmt.Sprintf("Keep %g lb until every set reaches %d reps.", *first.Weight, r.MaxReps)
	case *first.Weight+r.Increment > 10000:
		r.Reason = "Keep the last load. The next increment exceeds the input limit."
	default:
		increase = true
		basis := ""
		switch {
		case pairedDumbbells(strings.ToLower(name)):
			basis = " total (5 per hand)"
		case strings.Contains(strings.ToLower(name), "dumbbell"), strings.HasPrefix(strings.ToLower(name), "db "):
			basis = " per hand"
		}
		r.Reason = fmt.Sprintf("Every set reached %d reps at %g lb. Try +%g lb%s.", r.MaxReps, *first.Weight, r.Increment, basis)
	}

	if pace > 0 && !deload && !failure && !manual && r.Increment > 0 {
		if pace == 1 {
			r.Reason += " You typically increase each session."
		} else {
			r.Reason += fmt.Sprintf(" You typically increase every %d sessions.", pace)
		}
	}

	for i, s := range rows {
		weight, reps, done := *s.Weight, *s.Reps, false
		if increase {
			weight += r.Increment
			reps = r.MinReps
		}
		if deload {
			weight -= r.Increment
		}
		if addRep && i == shortest {
			reps++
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

func pairedDumbbells(name string) bool {
	return name == "bulgarian split squat with dumbbells" || name == "bulgarian split squat" || name == "bss"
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
	case pairedDumbbells(name):
		// Both dumbbells are logged together, in 5 lb steps per hand.
		r.Increment = 10
	case uses("barbell") || uses("trap_bar"):
		r.Increment = 10
	case uses("machine") || uses("cable") || has("machine", "cable"):
		r.MinReps, r.MaxReps = 8, 12
		r.Increment = 5
	case uses("dumbbell") || has("dumbbell", "db "):
		r.Increment = 5
	case has("barbell", "bb ", "trap bar") || name == "squat" || name == "back squat" || name == "deadlift" || name == "bench":
		r.Increment = 10
	}
	if has("curl", "raise", "fly", "flyes", "extension", "skull crusher", "skullcrusher", "pushdown", "face pull") {
		r.MinReps, r.MaxReps = 10, 15
	}
	if has("assisted", "assistance", "isometric", "rehab") {
		r.Increment = 0
	}
}
