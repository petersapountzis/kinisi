package store

import (
	"context"
	"database/sql"
	"errors"
	"path/filepath"
	"testing"

	"github.com/petersapountzis/kinisi/internal/training"
)

func TestWorkoutPersistence(t *testing.T) {
	path := filepath.Join(t.TempDir(), "kinisi.db")
	ctx := context.Background()
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	w := training.Workout{Date: "2026-12-23", Title: "Upper", Sets: []training.Set{{Exercise: "Bench", Reps: 5, Weight: 135, Unit: "lb"}, {Exercise: "Bench", Reps: 6, Weight: 60, Unit: "kg"}}}
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	if err = db.Close(); err != nil {
		t.Fatal(err)
	}
	db, err = Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	got, err := db.List(ctx, "2026-12-21", "2026-12-27")
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 1 || len(got[0].Sets) != 2 || got[0].Sets[1].Unit != "kg" {
		t.Fatalf("unexpected persisted workout: %+v", got)
	}
	w.Title = "Full body"
	w.Sets = w.Sets[:1]
	if err = db.Save(ctx, &w); err != nil {
		t.Fatal(err)
	}
	got, err = db.List(ctx, "2026-12-21", "2026-12-27")
	if err != nil || len(got) != 1 || got[0].Title != "Full body" || len(got[0].Sets) != 1 {
		t.Fatalf("update: %+v %v", got, err)
	}
	if err = db.Delete(ctx, w.ID); err != nil {
		t.Fatal(err)
	}
	if err = db.Delete(ctx, w.ID); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("missing delete: %v", err)
	}
}
