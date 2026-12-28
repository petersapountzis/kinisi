package store

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"regexp"
	"strconv"
	"strings"

	"github.com/petersapountzis/kinisi/internal/store/db/queries"
	"github.com/petersapountzis/kinisi/internal/training"
)

func (s *Store) SavePlan(ctx context.Context, p *training.Plan) error {
	if err := p.Validate(); err != nil {
		return err
	}
	targets, err := json.Marshal(p.Sets)
	if err != nil {
		return err
	}
	q := queries.New(s.db)
	if p.ID == 0 {
		result, err := q.CreatePlan(ctx, queries.CreatePlanParams{Date: p.Date, Title: p.Title, Kind: p.Kind, Status: p.Status, Notes: p.Notes, Targets: string(targets)})
		if err != nil {
			return err
		}
		p.ID, err = result.LastInsertId()
		return err
	}
	result, err := q.UpdatePlan(ctx, queries.UpdatePlanParams{ID: p.ID, Date: p.Date, Title: p.Title, Kind: p.Kind, Status: p.Status, Notes: p.Notes, Targets: string(targets)})
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return sql.ErrNoRows
	}
	return nil
}
func (s *Store) savedPlans(ctx context.Context, from, to string) ([]training.Plan, error) {
	rows, err := queries.New(s.db).ListPlans(ctx, queries.ListPlansParams{Date: from, Date_2: to})
	if err != nil {
		return nil, err
	}
	out := make([]training.Plan, 0, len(rows))
	for _, r := range rows {
		var sets []training.Set
		if err := json.Unmarshal([]byte(r.Targets), &sets); err != nil {
			return nil, err
		}
		out = append(out, training.Plan{Sets: sets, ID: r.ID, Date: r.Date, Title: r.Title, Kind: r.Kind, Status: r.Status, Notes: r.Notes})
	}
	return out, nil
}

func (s *Store) Plans(ctx context.Context, from, to string) ([]training.Plan, error) {
	out, err := s.savedPlans(ctx, from, to)
	if err != nil {
		return nil, err
	}
	// Derive links from the current recordings so a later import can invalidate
	// an ambiguous match without undoing a manual status change.
	candidates := make(map[string][]int)
	for i, p := range out {
		if p.Kind == "run" && p.Status != "skipped" {
			candidates[p.Date] = append(candidates[p.Date], i)
		}
	}
	if len(candidates) == 0 {
		return out, nil
	}
	activities, err := s.Activities(ctx, from, to)
	if err != nil {
		return nil, err
	}
	runs := make(map[string][]ImportedActivity)
	for _, a := range activities {
		if strings.Contains(strings.ToLower(a.Type.Key), "run") && len(a.StartLocal) >= 10 {
			day := a.StartLocal[:10]
			runs[day] = append(runs[day], a)
		}
	}
	for day, indices := range candidates {
		if len(indices) != 1 || len(runs[day]) != 1 {
			continue
		}
		p := &out[indices[0]]
		if p.Status != "planned" {
			continue
		}
		a := runs[day][0]
		p.Status = "completed"
		p.MatchedActivityID = a.ID
		p.RunComparison = runComparison(p.Title, a.Distance)
	}
	return out, nil
}
func (s *Store) DeletePlan(ctx context.Context, id int64) error {
	result, err := queries.New(s.db).DeletePlan(ctx, id)
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return sql.ErrNoRows
	}
	return nil
}

// Keep the title convention in sync with Plan.plannedMiles in WeeklyPlan.swift.
var mileTarget = regexp.MustCompile(`(?i)\b([0-9]+(?:[.,][0-9]+)?)\s*mi(?:les?)?\b`)

func runComparison(title string, meters *float64) string {
	match := mileTarget.FindStringSubmatch(title)
	if match == nil {
		return ""
	}
	miles, err := strconv.ParseFloat(strings.ReplaceAll(match[1], ",", "."), 64)
	if err != nil {
		return ""
	}
	label := fmt.Sprintf("%g mi planned", miles)
	if meters == nil || *meters < 0 {
		return label
	}
	delta := *meters/1609.344 - miles
	if delta > -0.005 && delta < 0.005 {
		return label
	}
	return label + " · " + strings.Replace(fmt.Sprintf("%+.2f mi", delta), "-", "−", 1)
}
