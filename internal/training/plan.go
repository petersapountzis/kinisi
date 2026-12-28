package training

import (
	"errors"
	"strings"
	"time"
)

// Plan is distinct from a completed workout or imported activity.
type Plan struct {
	MatchedActivityID int64  `json:"matchedActivityId,omitempty"`
	RunComparison     string `json:"runComparison,omitempty"`
	Sets              []Set  `json:"sets"`
	ID                int64  `json:"id"`
	Date              string `json:"date"`
	Title             string `json:"title"`
	Kind              string `json:"kind"`
	Status            string `json:"status"`
	Notes             string `json:"notes"`
}

func (p *Plan) Validate() error {
	p.Title = strings.TrimSpace(p.Title)
	p.Notes = strings.TrimSpace(p.Notes)
	if _, err := time.Parse("2006-01-02", p.Date); err != nil {
		return errors.New("enter a valid date")
	}
	if len(p.Title) == 0 || len(p.Title) > 100 {
		return errors.New("title must be between 1 and 100 characters")
	}
	if p.Kind != "run" && p.Kind != "strength" {
		return errors.New("choose run or strength")
	}
	if p.Status != "planned" && p.Status != "completed" && p.Status != "skipped" {
		return errors.New("choose a valid status")
	}
	if len(p.Notes) > 10000 {
		return errors.New("notes are too long")
	}
	if p.Kind != "strength" && len(p.Sets) > 0 {
		return errors.New("only strength plans can have sets")
	}
	if p.Sets == nil {
		p.Sets = []Set{}
	}
	return validatePrescription(p.Title, p.Sets)
}

type Routine struct {
	ID    int64  `json:"id"`
	Title string `json:"title"`
	Notes string `json:"notes"`
	Sets  []Set  `json:"sets"`
}

func (r *Routine) Validate() error {
	r.Title = strings.TrimSpace(r.Title)
	r.Notes = strings.TrimSpace(r.Notes)
	if len(r.Notes) > 10000 {
		return errors.New("notes are too long")
	}
	if len(r.Sets) == 0 {
		return errors.New("add an exercise before saving")
	}
	return validatePrescription(r.Title, r.Sets)
}

func validatePrescription(title string, sets []Set) error {
	// A prescribed load and rep count never count as completed work.
	for i := range sets {
		sets[i].Completed = new(bool)
		sets[i].RIR = nil
	}
	return (&Workout{Title: title, Sets: sets}).validateTargets()
}
