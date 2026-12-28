// Package store persists training data in SQLite.
package store

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"strings"

	"github.com/petersapountzis/kinisi/internal/store/db"
	"github.com/petersapountzis/kinisi/internal/store/db/queries"
	"github.com/petersapountzis/kinisi/internal/training"
	_ "modernc.org/sqlite"
)

type Store struct {
	db           *sql.DB
	excludedRuns map[int64]string
}

func Open(path string) (*Store, error) {
	conn, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	conn.SetMaxOpenConns(1)
	if _, err = conn.Exec("PRAGMA foreign_keys = ON"); err == nil {
		err = db.Migrate(context.Background(), conn)
	}
	if err != nil {
		conn.Close()
		return nil, fmt.Errorf("initialize database: %w", err)
	}
	if err = (&Store{db: conn}).reconcileOnOpen(context.Background()); err != nil {
		conn.Close()
		return nil, fmt.Errorf("link strength activities: %w", err)
	}
	return &Store{db: conn}, nil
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
	q := queries.New(tx)
	if w.SourcePlanID != nil {
		// Claim the plan in the same transaction as its workout and sets.
		result, err := q.ConsumeStrengthPlan(ctx, *w.SourcePlanID)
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
	}
	if w.ID == 0 {
		result, err := q.CreateWorkout(ctx, queries.CreateWorkoutParams{Date: w.Date, Title: w.Title, Notes: w.Notes, GarminActivityID: nullableID(w.GarminActivityID)})
		if err != nil {
			return err
		}
		w.ID, err = result.LastInsertId()
		if err != nil {
			return err
		}
	} else {
		result, err := q.UpdateWorkout(ctx, queries.UpdateWorkoutParams{ID: w.ID, Date: w.Date, Title: w.Title, Notes: w.Notes, GarminActivityID: nullableID(w.GarminActivityID)})
		if err != nil {
			return err
		}
		count, err := result.RowsAffected()
		if err != nil {
			return err
		}
		if count == 0 {
			return sql.ErrNoRows
		}
		if err = q.DeleteWorkoutSets(ctx, w.ID); err != nil {
			return err
		}
	}
	for i, set := range w.Sets {
		if err = q.AddSet(ctx, queries.AddSetParams{WorkoutID: w.ID, Position: int64(i), StartsCard: boolInt(set.StartsCard), Exercise: set.Exercise, Reps: nullableInt(set.Reps), DurationSeconds: nullableInt(set.DurationSeconds), Rir: nullableInt(set.RIR), Weight: nullable(set.Weight), Unit: set.Unit, Completed: boolInt(*set.Completed), ExerciseID: nullableString(set.ExerciseID)}); err != nil {
			return err
		}
	}
	if err = reconcileStrength(ctx, q); err != nil {
		return err
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	w.SourcePlanID = nil
	return nil
}
func (s *Store) List(ctx context.Context, from, to string) ([]training.Workout, error) {
	rows, err := queries.New(s.db).ListWorkoutSets(ctx, queries.ListWorkoutSetsParams{Date: from, Date_2: to})
	if err != nil {
		return nil, err
	}
	out := []training.Workout{}
	var last int64
	for _, row := range rows {
		if len(out) == 0 || row.ID != last {
			out = append(out, training.Workout{ID: row.ID, Date: row.Date, Title: row.Title, Notes: row.Notes, GarminActivityID: optionalID(row.GarminActivityID), Sets: []training.Set{}})
			last = row.ID
		}
		if row.Exercise.Valid {
			out[len(out)-1].Sets = append(out[len(out)-1].Sets, training.Set{StartsCard: row.StartsCard.Int64 != 0, Exercise: row.Exercise.String, ExerciseID: optionalString(row.ExerciseID), Reps: optionalInt(row.Reps), DurationSeconds: optionalInt(row.DurationSeconds), RIR: optionalInt(row.Rir), Weight: optional(row.Weight), Unit: row.Unit.String, Completed: optionalBool(row.Completed)})
		}
	}
	return out, nil
}
func (s *Store) Delete(ctx context.Context, id int64) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	q := queries.New(tx)
	result, err := q.DeleteWorkout(ctx, id)
	if err != nil {
		return err
	}
	count, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if count == 0 {
		return sql.ErrNoRows
	}
	if err = reconcileStrength(ctx, q); err != nil {
		return err
	}
	return tx.Commit()
}

func reconcileStrength(ctx context.Context, q *queries.Queries) error {
	for _, step := range []func(context.Context) error{q.ClearAmbiguousAutomaticStrength, q.DeleteStaleAutomaticStrength, q.FindAutomaticStrengthLinks, q.ApplyAutomaticStrengthLinks} {
		if err := step(ctx); err != nil {
			return err
		}
	}
	return nil
}
func (s *Store) reconcileOnOpen(ctx context.Context) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err = reconcileStrength(ctx, queries.New(tx)); err != nil {
		return err
	}
	return tx.Commit()
}

func nullableID(id *int64) sql.NullInt64 {
	if id == nil {
		return sql.NullInt64{}
	}
	return sql.NullInt64{Int64: *id, Valid: true}
}
func optionalID(id sql.NullInt64) *int64 {
	if !id.Valid {
		return nil
	}
	return &id.Int64
}

func nullableString(value *string) sql.NullString {
	if value == nil {
		return sql.NullString{}
	}
	return sql.NullString{String: *value, Valid: true}
}
func optionalString(value sql.NullString) *string {
	if !value.Valid {
		return nil
	}
	return &value.String
}

func nullableInt(value *int) sql.NullInt64 {
	if value == nil {
		return sql.NullInt64{}
	}
	return sql.NullInt64{Int64: int64(*value), Valid: true}
}
func optionalInt(value sql.NullInt64) *int {
	if !value.Valid {
		return nil
	}
	result := int(value.Int64)
	return &result
}

func boolInt(value bool) int64 {
	if value {
		return 1
	}
	return 0
}
func optionalBool(value sql.NullInt64) *bool {
	if !value.Valid {
		return nil
	}
	result := value.Int64 != 0
	return &result
}

// Swift Int on iPhone has an inclusive lower bound and an exclusive upper bound.
func fitsDisplayInt(value float64) bool {
	rounded := math.Round(value)
	return rounded >= -1<<63 && rounded < 1<<63
}

// ValidateBackupReads exercises typed reads without running Open's link reconciliation.
// SQLite integrity checks alone allow text in numeric columns.
func ValidateBackupReads(ctx context.Context, conn *sql.DB) error {
	s := &Store{db: conn}
	// Include all ISO dates and timestamps, even outside the app's display range.
	const end = "\xff"
	workouts, err := s.List(ctx, "", end)
	if err := checkRecords(workouts, err); err != nil {
		return fmt.Errorf("unreadable workouts: %w", err)
	}
	// Mirror LiftSet.volumePounds and bound absolute volume so opposite signs
	// cannot hide overflow in a displayed subset of workouts.
	var volume float64
	for _, workout := range workouts {
		// Recap sums are independent of load, including timed and bodyweight sets.
		var reps, duration int
		for _, set := range workout.Sets {
			if set.Completed == nil || !*set.Completed {
				continue
			}
			if n := set.Reps; n != nil {
				if *n < 0 || *n > math.MaxInt-reps {
					return fmt.Errorf("workout %d reps exceed display range", workout.ID)
				}
				reps += *n
			}
			if n := set.DurationSeconds; n != nil {
				if *n < 0 || *n > math.MaxInt-duration {
					return fmt.Errorf("workout %d duration exceeds display range", workout.ID)
				}
				duration += *n
			}
			if set.Weight == nil || set.Reps == nil {
				continue
			}
			pounds := *set.Weight
			if set.Unit == "kg" {
				pounds *= 2.20462262185
			}
			total := pounds * float64(*set.Reps)
			switch strings.ToLower(set.Exercise) {
			case "dumbbell bench press", "db bench", "db bench press", "dumbbell bench":
				total *= 2
			}
			volume += math.Abs(total)
			if !fitsDisplayInt(volume) {
				return fmt.Errorf("workout volume exceeds display range")
			}
		}
	}
	activities, err := queries.New(conn).ListGarminActivities(ctx, queries.ListGarminActivitiesParams{StartedLocal_2: end})
	if err := checkRecords(activities, err); err != nil {
		return fmt.Errorf("unreadable activities: %w", err)
	}
	// Dashboard converts rounded minutes and running pace to Swift Int64.
	// Bound absolute seconds so any displayed subset also fits.
	var seconds float64
	for _, a := range activities {
		if !fitsDisplayInt(a.AverageHr.Float64) || !fitsDisplayInt(a.MaxHr.Float64) {
			return fmt.Errorf("activity %d heart rate exceeds display range", a.ID)
		}
		if !fitsDisplayInt(a.ElevationGainM.Float64 * 3.28084) {
			return fmt.Errorf("activity %d elevation exceeds display range", a.ID)
		}
		duration := a.DurationS.Float64
		seconds += math.Abs(duration)
		if !fitsDisplayInt(seconds / 60) {
			return fmt.Errorf("activity durations exceed display range")
		}
		if distance := a.DistanceM.Float64; distance > 0 && duration > 0 && strings.Contains(strings.ToLower(a.ActivityType), "run") {
			if !fitsDisplayInt(duration * 1609.344 / distance) {
				return fmt.Errorf("activity %d pace exceeds display range", a.ID)
			}
		}
	}
	plans, err := s.savedPlans(ctx, "", end)
	if err := checkRecords(plans, err); err != nil {
		return fmt.Errorf("unreadable plans: %w", err)
	}
	// Swift requires an array and a non-null Boolean for every target.
	for _, plan := range plans {
		if plan.Sets == nil {
			return fmt.Errorf("plan %d has null targets", plan.ID)
		}
		for _, set := range plan.Sets {
			if set.Completed == nil {
				return fmt.Errorf("plan %d target lacks completed flag", plan.ID)
			}
		}
	}
	routines, err := s.Routines(ctx)
	if err := checkRecords(routines, err); err != nil {
		return fmt.Errorf("unreadable routines: %w", err)
	}
	for _, routine := range routines {
		for _, set := range routine.Sets {
			if set.Completed == nil || *set.Completed {
				return fmt.Errorf("invalid routine %d completion flag", routine.ID)
			}
		}
		if err := routine.Validate(); err != nil {
			return fmt.Errorf("invalid routine %d: %w", routine.ID, err)
		}
	}
	if err := checkRecords(s.Food(ctx, "", end)); err != nil {
		return fmt.Errorf("unreadable food entries: %w", err)
	}
	if _, err := s.GarminSyncState(ctx); err != nil {
		return fmt.Errorf("unreadable sync state: %w", err)
	}
	return nil
}

// SQLite REAL values can scan successfully as infinities, which the mobile
// API cannot encode. Check one record at a time to bound the JSON buffer.
func checkRecords[T any](records []T, err error) error {
	if err != nil {
		return err
	}
	enc := json.NewEncoder(io.Discard)
	for i := range records {
		if err := enc.Encode(&records[i]); err != nil {
			return err
		}
	}
	return nil
}
