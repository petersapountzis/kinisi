package coach

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"errors"
	"time"

	"github.com/petersapountzis/kinisi/internal/training"
)

//go:embed schedule.schema.json
var ScheduleSchema string

// Drafts carry no persisted IDs. A separate user action creates each plan.
type Drafts struct {
	Action  string          `json:"action"`
	Message string          `json:"message"`
	Plans   []training.Plan `json:"plans"`
}

type prescription struct {
	ID            string `json:"exercise_id"`
	Sets          int
	Reps, Seconds *int
	Weight        *float64
	Unit          string
}

func ParseSchedule(raw []byte, today time.Time) (Drafts, error) {
	invalid := errors.New("invalid training schedule")
	var shape wireShape
	if len(raw) > 64<<10 || json.Unmarshal([]byte(ScheduleSchema), &shape) != nil || shape.check(json.NewDecoder(bytes.NewReader(raw))) != nil {
		return Drafts{}, invalid
	}
	var reply struct {
		Action, Message string
		Sessions        []struct {
			Date, Kind, Title, Notes string
			Exercises                []prescription
		}
	}
	if json.Unmarshal(raw, &reply) != nil || !validText(reply.Message, 1000) || len(reply.Sessions) > 7 {
		return Drafts{}, invalid
	}
	out := Drafts{reply.Action, reply.Message, []training.Plan{}}
	switch reply.Action {
	case "clarify", "safety_stop":
		if len(reply.Sessions) != 0 {
			return Drafts{}, invalid
		}
		return out, nil
	case "propose":
		if len(reply.Sessions) == 0 {
			return Drafts{}, invalid
		}
	default:
		return Drafts{}, invalid
	}
	seen := map[string]bool{}
	for _, s := range reply.Sessions {
		key := s.Date + "|" + s.Title
		if s.Date < today.Format(time.DateOnly) || s.Date > today.AddDate(0, 0, 27).Format(time.DateOnly) || seen[key] || len(s.Exercises) > 20 || len(s.Notes) > 2000 {
			return Drafts{}, invalid
		}
		seen[key] = true
		p := training.Plan{Title: s.Title, Date: s.Date, Kind: s.Kind, Status: "planned", Notes: s.Notes, Sets: []training.Set{}}
		if (s.Kind == "strength") != (len(s.Exercises) > 0) {
			return Drafts{}, invalid
		}
		for _, x := range s.Exercises {
			if x.Sets < 1 || x.Sets > 10 || len(p.Sets)+x.Sets > 100 || (x.Reps == nil) == (x.Seconds == nil) || x.Seconds != nil && *x.Seconds <= 0 || x.Unit != "kg" && x.Unit != "lb" {
				return Drafts{}, invalid
			}
			for range x.Sets {
				p.Sets = append(p.Sets, training.Set{ExerciseID: &x.ID, Reps: x.Reps, DurationSeconds: x.Seconds, Weight: x.Weight, Unit: x.Unit})
			}
		}
		// Resolve catalog names and enforce exactly the same limits as POST /api/plans.
		if err := p.Validate(); err != nil {
			return Drafts{}, invalid
		}
		out.Plans = append(out.Plans, p)
	}
	return out, nil
}
