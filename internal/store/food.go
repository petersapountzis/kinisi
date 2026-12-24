package store

import (
	"context"
	"database/sql"
	"github.com/petersapountzis/kinisi/internal/store/db/queries"
	"github.com/petersapountzis/kinisi/internal/training"
)

func (s *Store) SaveFood(ctx context.Context, f *training.FoodEntry) error {
	if err := f.Validate(); err != nil {
		return err
	}
	q := queries.New(s.db)
	if f.ID == 0 {
		result, err := q.CreateFood(ctx, queries.CreateFoodParams{Date: f.Date, Description: f.Description, ProteinG: nullable(f.ProteinG)})
		if err != nil {
			return err
		}
		f.ID, err = result.LastInsertId()
		return err
	}
	result, err := q.UpdateFood(ctx, queries.UpdateFoodParams{ID: f.ID, Date: f.Date, Description: f.Description, ProteinG: nullable(f.ProteinG)})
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
func (s *Store) Food(ctx context.Context, from, to string) ([]training.FoodEntry, error) {
	rows, err := queries.New(s.db).ListFood(ctx, queries.ListFoodParams{Date: from, Date_2: to})
	if err != nil {
		return nil, err
	}
	out := make([]training.FoodEntry, 0, len(rows))
	for _, r := range rows {
		out = append(out, training.FoodEntry{ID: r.ID, Date: r.Date, Description: r.Description, ProteinG: optional(r.ProteinG)})
	}
	return out, nil
}
func (s *Store) DeleteFood(ctx context.Context, id int64) error {
	result, err := queries.New(s.db).DeleteFood(ctx, id)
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
