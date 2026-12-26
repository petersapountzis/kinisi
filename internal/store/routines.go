package store

import (
	"context"
	"database/sql"
	"encoding/json"

	"github.com/petersapountzis/kinisi/internal/training"
)

func (s *Store) Routines(ctx context.Context) ([]training.Routine, error) {
	rows, err := s.db.QueryContext(ctx, "SELECT id,title,notes,targets FROM routines ORDER BY title COLLATE NOCASE,id")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []training.Routine{}
	for rows.Next() {
		var r training.Routine
		var targets string
		if err := rows.Scan(&r.ID, &r.Title, &r.Notes, &targets); err != nil {
			return nil, err
		}
		if err := json.Unmarshal([]byte(targets), &r.Sets); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Store) SaveRoutine(ctx context.Context, r *training.Routine) error {
	if err := r.Validate(); err != nil {
		return err
	}
	targets, err := json.Marshal(r.Sets)
	if err != nil {
		return err
	}
	if r.ID == 0 {
		res, err := s.db.ExecContext(ctx, "INSERT INTO routines(title,notes,targets) VALUES(?,?,?)", r.Title, r.Notes, string(targets))
		if err != nil {
			return err
		}
		r.ID, err = res.LastInsertId()
		return err
	}
	return routineChanged(s.db.ExecContext(ctx, "UPDATE routines SET title=?,notes=?,targets=? WHERE id=?", r.Title, r.Notes, string(targets), r.ID))
}

func (s *Store) DeleteRoutine(ctx context.Context, id int64) error {
	return routineChanged(s.db.ExecContext(ctx, "DELETE FROM routines WHERE id=?", id))
}

func routineChanged(res sql.Result, err error) error {
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err == nil && n == 0 {
		return sql.ErrNoRows
	}
	return err
}
