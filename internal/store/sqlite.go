// Package store persists training data in SQLite.
package store

import (
	"context"
	"database/sql"
	"fmt"

	"github.com/petersapountzis/kinisi/internal/training"
	_ "modernc.org/sqlite"
)

type Store struct{ db *sql.DB }

func Open(path string) (*Store, error) {
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	_, err = db.Exec(`PRAGMA foreign_keys = ON;
 CREATE TABLE IF NOT EXISTS workouts (id INTEGER PRIMARY KEY, date TEXT NOT NULL, title TEXT NOT NULL);
 CREATE TABLE IF NOT EXISTS sets (id INTEGER PRIMARY KEY, workout_id INTEGER NOT NULL REFERENCES workouts(id) ON DELETE CASCADE, position INTEGER NOT NULL, exercise TEXT NOT NULL, reps INTEGER NOT NULL, weight REAL NOT NULL, unit TEXT NOT NULL);
 CREATE INDEX IF NOT EXISTS workouts_date ON workouts(date);`)
	if err != nil {
		db.Close()
		return nil, fmt.Errorf("initialize database: %w", err)
	}
	return &Store{db}, nil
}
func (s *Store) Close() error { return s.db.Close() }
func (s *Store) Save(ctx context.Context, w *training.Workout) error {
	if err := w.Validate(); err != nil {
		return err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if w.ID == 0 {
		res, err := tx.ExecContext(ctx, `INSERT INTO workouts(date,title) VALUES(?,?)`, w.Date, w.Title)
		if err != nil {
			return err
		}
		w.ID, err = res.LastInsertId()
		if err != nil {
			return err
		}
	} else {
		res, err := tx.ExecContext(ctx, `UPDATE workouts SET date=?,title=? WHERE id=?`, w.Date, w.Title, w.ID)
		if err != nil {
			return err
		}
		n, err := res.RowsAffected()
		if err != nil {
			return err
		}
		if n == 0 {
			return sql.ErrNoRows
		}
		if _, err = tx.ExecContext(ctx, `DELETE FROM sets WHERE workout_id=?`, w.ID); err != nil {
			return err
		}
	}
	for i, set := range w.Sets {
		if _, err = tx.ExecContext(ctx, `INSERT INTO sets(workout_id,position,exercise,reps,weight,unit) VALUES(?,?,?,?,?,?)`, w.ID, i, set.Exercise, set.Reps, set.Weight, set.Unit); err != nil {
			return err
		}
	}
	return tx.Commit()
}
func (s *Store) List(ctx context.Context, from, to string) ([]training.Workout, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT w.id,w.date,w.title,s.exercise,s.reps,s.weight,s.unit FROM workouts w JOIN sets s ON s.workout_id=w.id WHERE w.date>=? AND w.date<=? ORDER BY w.date,w.id,s.position`, from, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []training.Workout{}
	var last int64
	for rows.Next() {
		var w training.Workout
		var set training.Set
		if err = rows.Scan(&w.ID, &w.Date, &w.Title, &set.Exercise, &set.Reps, &set.Weight, &set.Unit); err != nil {
			return nil, err
		}
		if len(out) == 0 || w.ID != last {
			out = append(out, w)
			last = w.ID
		}
		out[len(out)-1].Sets = append(out[len(out)-1].Sets, set)
	}
	return out, rows.Err()
}
func (s *Store) Delete(ctx context.Context, id int64) error {
	res, err := s.db.ExecContext(ctx, `DELETE FROM workouts WHERE id=?`, id)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return sql.ErrNoRows
	}
	return nil
}
