// Package training contains Kinisi's strength-training data and validation.
package training

import (
	"errors"
	"strings"
	"time"

	"github.com/petersapountzis/kinisi/internal/catalog"
)

type Set struct {
	StartsCard      bool     `json:"starts_card,omitempty"`
	Exercise        string   `json:"exercise"`
	ExerciseID      *string  `json:"exercise_id,omitempty"`
	DurationSeconds *int     `json:"duration_seconds,omitempty"`
	Reps            *int     `json:"reps"`
	Weight          *float64 `json:"weight"`
	Unit            string   `json:"unit"`
	RIR             *int     `json:"rir,omitempty"`
	Completed       *bool    `json:"completed,omitempty"`
}
type Workout struct {
	SourcePlanID     *int64 `json:"source_plan_id,omitempty"`
	Notes            string `json:"notes,omitempty"`
	ID               int64  `json:"id"`
	Date             string `json:"date"`
	Title            string `json:"title"`
	GarminActivityID *int64 `json:"garmin_activity_id"`
	Sets             []Set  `json:"sets"`
}

func (w *Workout) Validate() error {
	w.Title = strings.TrimSpace(w.Title)
	if w.SourcePlanID != nil && (w.ID != 0 || *w.SourcePlanID <= 0 || len(w.Sets) == 0) {
		return errors.New("start a strength plan with at least one set in a new workout")
	}
	w.Notes = strings.TrimSpace(w.Notes)
	if len(w.Notes) > 10000 {
		return errors.New("notes are too long")
	}
	if w.GarminActivityID != nil && *w.GarminActivityID <= 0 {
		return errors.New("invalid Garmin activity")
	}
	if _, err := time.Parse("2006-01-02", w.Date); err != nil {
		return errors.New("enter a valid date")
	}
	return w.validateTargets()
}

func (w *Workout) validateTargets() error {
	if len(w.Title) == 0 || len(w.Title) > 100 {
		return errors.New("title must be between 1 and 100 characters")
	}
	if len(w.Sets) > 100 {
		return errors.New("a workout can have at most 100 sets")
	}
	for i := range w.Sets {
		s := &w.Sets[i]
		s.Exercise = strings.TrimSpace(s.Exercise)
		if s.ExerciseID != nil {
			library, err := catalog.Load()
			if err != nil {
				return errors.New("exercise catalog unavailable")
			}
			exercise, ok := library.Lookup(*s.ExerciseID)
			if !ok {
				return errors.New("unknown exercise")
			}
			s.Exercise = exercise.Name
		}
		if len(s.Exercise) == 0 || len(s.Exercise) > 100 {
			return errors.New("each set needs an exercise name")
		}
		if (s.Reps != nil && (*s.Reps < 1 || *s.Reps > 1000)) || (s.Weight != nil && (*s.Weight < 0 || *s.Weight > 10000)) {
			return errors.New("enter valid reps and weight")
		}
		if s.RIR != nil && (*s.RIR < 0 || *s.RIR > 5) {
			return errors.New("reps in reserve must be between 0 and 5")
		}
		if seconds := s.DurationSeconds; seconds != nil {
			if s.Reps != nil || s.RIR != nil {
				return errors.New("timed sets cannot include reps or reps in reserve")
			}
			if *seconds < 0 || *seconds > 86400 || (*seconds == 0 && s.Completed != nil && *s.Completed) {
				return errors.New("enter between 1 and 86,400 seconds for a completed set")
			}
			if s.Completed == nil {
				completed := *seconds > 0
				s.Completed = &completed
			}
		} else if s.Completed == nil {
			completed := s.Reps != nil && s.Weight != nil
			s.Completed = &completed
		}
		if *s.Completed && s.DurationSeconds == nil && (s.Reps == nil || s.Weight == nil) {
			return errors.New("completed sets need reps and weight")
		}
		if s.Unit != "lb" && s.Unit != "kg" {
			return errors.New("choose lb or kg")
		}
	}
	return nil
}
