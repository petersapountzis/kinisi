package store

import (
	"context"
	"database/sql"
	"encoding/json"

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
func (s *Store) Plans(ctx context.Context, from, to string) ([]training.Plan, error) {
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
