package store

import (
	"context"
	"database/sql"
	"errors"
	"path/filepath"
	"testing"

	"github.com/petersapountzis/kinisi/internal/training"
)

func TestPlanLifecycle(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "data.db")
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	p := training.Plan{Date: "2026-12-23", Title: "Easy run", Kind: "run", Status: "planned", Notes: "Comfortable"}
	if err = db.SavePlan(ctx, &p); err != nil {
		t.Fatal(err)
	}
	db.Close()
	db, err = Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	got, err := db.Plans(ctx, "2026-12-21", "2026-12-27")
	if err != nil || len(got) != 1 || got[0].Notes != "Comfortable" {
		t.Fatalf("read plan: %+v %v", got, err)
	}
	p.Date = "2026-12-25"
	p.Status = "completed"
	if err = db.SavePlan(ctx, &p); err != nil {
		t.Fatal(err)
	}
	got, err = db.Plans(ctx, "2026-12-25", "2026-12-25")
	if err != nil || len(got) != 1 || got[0].Status != "completed" {
		t.Fatalf("update plan: %+v %v", got, err)
	}
	if err = db.DeletePlan(ctx, p.ID); err != nil {
		t.Fatal(err)
	}
	if err = db.DeletePlan(ctx, p.ID); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("missing delete: %v", err)
	}
}
func TestRejectInvalidPlan(t *testing.T) {
	p := training.Plan{Date: "2026-12-23", Title: "Run", Kind: "run", Status: "unknown"}
	if p.Validate() == nil {
		t.Fatal("invalid status accepted")
	}
}
