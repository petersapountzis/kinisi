package training

import (
	"errors"
	"strings"
	"time"
)

// Plan is distinct from a completed workout or imported activity.
type Plan struct {
	ID     int64  `json:"id"`
	Date   string `json:"date"`
	Title  string `json:"title"`
	Kind   string `json:"kind"`
	Status string `json:"status"`
	Notes  string `json:"notes"`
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
	return nil
}
