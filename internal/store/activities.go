package store

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"time"

	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/store/db/queries"
)

type ImportedActivity struct {
	garmin.Activity
	Notes string `json:"notes"`
}

func nullable(value *float64) sql.NullFloat64 {
	if value == nil {
		return sql.NullFloat64{}
	}
	return sql.NullFloat64{Float64: *value, Valid: true}
}
func optional(value sql.NullFloat64) *float64 {
	if !value.Valid {
		return nil
	}
	return &value.Float64
}

// ImportActivities inserts or updates a complete batch without overwriting user notes.
func (s *Store) ImportActivities(ctx context.Context, activities []garmin.Activity) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	q := queries.New(tx)
	if err = s.importActivities(ctx, q, activities); err != nil {
		return err
	}
	if err = reconcileStrength(ctx, q); err != nil {
		return err
	}
	return tx.Commit()
}
func (s *Store) importActivities(ctx context.Context, q *queries.Queries, activities []garmin.Activity) error {
	for _, a := range activities {
		if a.ID <= 0 || len(a.StartLocal) < 10 {
			return errors.New("Garmin activity is missing an ID or local start date")
		}
		if _, err := time.Parse("2006-01-02", a.StartLocal[:10]); err != nil {
			return errors.New("Garmin activity has an invalid local start date")
		}
		if start, excluded := s.excludedRuns[a.ID]; excluded && a.Type.Key == "running" && a.StartGMT == start {
			continue
		}
		err := q.UpsertGarminActivity(ctx, queries.UpsertGarminActivityParams{ID: a.ID, Name: a.Name, ActivityType: a.Type.Key, StartedLocal: a.StartLocal, StartedGmt: a.StartGMT, DistanceM: nullable(a.Distance), DurationS: nullable(a.Duration), AverageHr: nullable(a.AverageHR), MaxHr: nullable(a.MaxHR), ElevationGainM: nullable(a.ElevationGain)})
		if err != nil {
			return err
		}
	}
	return nil
}
func (s *Store) GarminSyncState(ctx context.Context) (garmin.SyncCheckpoint, error) {
	row, err := queries.New(s.db).GetGarminSyncState(ctx)
	if errors.Is(err, sql.ErrNoRows) {
		return garmin.SyncCheckpoint{}, nil
	}
	if err != nil {
		return garmin.SyncCheckpoint{}, err
	}
	last, err := time.Parse(time.RFC3339Nano, row.LastSuccess)
	if err != nil {
		return garmin.SyncCheckpoint{}, err
	}
	full, err := time.Parse(time.RFC3339Nano, row.LastFullSuccess)
	if err != nil {
		return garmin.SyncCheckpoint{}, err
	}
	return garmin.SyncCheckpoint{LastSuccess: last, LastFullSuccess: full}, nil
}

// SaveGarminSync atomically commits an import and its checkpoint.
func (s *Store) SaveGarminSync(ctx context.Context, activities []garmin.Activity, state garmin.SyncCheckpoint) error {
	if state.LastSuccess.IsZero() || state.LastFullSuccess.IsZero() {
		return errors.New("invalid Garmin checkpoint")
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	q := queries.New(tx)
	if err = s.importActivities(ctx, q, activities); err != nil {
		return err
	}
	if err = reconcileStrength(ctx, q); err != nil {
		return err
	}
	if err = q.SetGarminSyncState(ctx, queries.SetGarminSyncStateParams{LastSuccess: state.LastSuccess.UTC().Format(time.RFC3339Nano), LastFullSuccess: state.LastFullSuccess.UTC().Format(time.RFC3339Nano)}); err != nil {
		return err
	}
	return tx.Commit()
}
func (s *Store) Activities(ctx context.Context, from, to string) ([]ImportedActivity, error) {
	end, err := time.Parse("2006-01-02", to)
	if err != nil {
		return nil, err
	}
	if _, err = time.Parse("2006-01-02", from); err != nil {
		return nil, err
	}
	if to < from {
		return nil, errors.New("invalid date range")
	}
	rows, err := queries.New(s.db).ListGarminActivities(ctx, queries.ListGarminActivitiesParams{StartedLocal: from, StartedLocal_2: end.AddDate(0, 0, 1).Format("2006-01-02")})
	if err != nil {
		return nil, err
	}
	out := make([]ImportedActivity, 0, len(rows))
	for _, r := range rows {
		out = append(out, ImportedActivity{Activity: garmin.Activity{ID: r.ID, Name: r.Name, Type: garmin.ActivityType{Key: r.ActivityType}, StartLocal: r.StartedLocal, StartGMT: r.StartedGmt, Distance: optional(r.DistanceM), Duration: optional(r.DurationS), AverageHR: optional(r.AverageHr), MaxHR: optional(r.MaxHr), ElevationGain: optional(r.ElevationGainM)}, Notes: r.Notes})
	}
	return out, nil
}
func (s *Store) SetActivityNotes(ctx context.Context, id int64, notes string) error {
	if len(notes) > 10000 {
		return errors.New("notes are too long")
	}
	res, err := queries.New(s.db).UpdateGarminNotes(ctx, queries.UpdateGarminNotesParams{ID: id, Notes: strings.TrimSpace(notes)})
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

// ExcludeRuns applies a device-local list before exposing the store to readers.
// Match both ID and UTC start, and refuse to remove a linked activity.
func (s *Store) ExcludeRuns(ctx context.Context, runs map[int64]string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for id, start := range runs {
		if id <= 0 || id >= 1<<51 {
			return errors.New("invalid excluded Garmin ID")
		}
		if _, err := time.Parse(time.DateTime, start); err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM garmin_activities
   WHERE id=? AND started_gmt=? AND activity_type='running'
   AND NOT EXISTS (SELECT 1 FROM workouts WHERE garmin_activity_id=garmin_activities.id)`, id, start); err != nil {
			return err
		}
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	s.excludedRuns = runs
	return nil
}
